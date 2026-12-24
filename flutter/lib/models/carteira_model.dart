import 'dart:convert';

import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../common/widgets/peers_view.dart';
import 'carteira_data.dart';
import 'model.dart';
import 'peer_model.dart';
import 'platform_model.dart';

const kOptionCarteiraData = 'carteira-data';
const kOptionCarteiraSession = 'carteira-session';

/// Observable wrapper around [CarteiraData] with local persistence via
/// flutter options (RustDesk2.toml). Follows the ab_model.dart pattern.
class CarteiraModel {
  WeakReference<FFI>? parent;

  CarteiraModel(this.parent) {
    peersModel = Peers(
        name: PeersModelName.carteira,
        getInitPeers: null,
        loadEvent: LoadEvent.carteira);
  }

  final peers = <CarteiraPeer>[].obs;
  final groups = <String>[].obs;
  final networkSections = <String, Set<String>>{}.obs;

  late final Peers peersModel;

  CarteiraData _data = CarteiraData();
  CarteiraData _local = CarteiraData();
  bool _loaded = false;
  static const _apiHost = 'rustdesk.devstartx.vps-kinghost.net';
  final account = RxnString();
  final syncError = RxnString();
  final syncing = false.obs;
  String? _token;
  int _revision = 0;

  Future<Map<String, dynamic>> _request(String method, String path,
      {String? token, Map<String, dynamic>? body}) async {
    final client = http.Client();
    try {
      final request = http.Request(method, Uri.https(_apiHost, path))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await client.send(request).then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 204) return {};
      if (response.statusCode == 401) {
        if (token != null) _dropSession();
        throw const FormatException('Confira seu login ou entre novamente.');
      }
      if (response.statusCode == 403) {
        throw const FormatException('Acesso recusado pelo servidor da carteira.');
      }
      if (response.statusCode == 409 && path == '/suporte/contas') {
        throw const FormatException('Já existe uma conta com este e-mail.');
      }
      if (response.statusCode == 409) {
        throw const FormatException('A carteira mudou em outro computador. Atualize e tente novamente.');
      }
      if (response.statusCode == 400) {
        if (path == '/suporte/carteira') {
          throw const FormatException('A carteira excede os limites aceitos pelo servidor. Confira os nomes e a quantidade de dispositivos e grupos.');
        }
        throw const FormatException('Confira o e-mail e use uma senha de pelo menos 8 caracteres.');
      }
      if (response.statusCode == 429) {
        throw const FormatException('Muitas tentativas. Aguarde alguns minutos e tente de novo.');
      }
      if (response.statusCode != 200) {
        throw const FormatException('Serviço da Carteira indisponível.');
      }
      return jsonDecode(response.body) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  Future<bool> _runSync(Future<void> Function() action) async {
    if (syncing.value) {
      syncError.value = 'Aguarde a sincronização atual terminar e tente novamente.';
      return false;
    }
    syncing.value = true;
    syncError.value = null;
    try {
      await action();
      return true;
    } on FormatException catch (error) {
      syncError.value = error.message;
      return false;
    } catch (_) {
      syncError.value = 'Não foi possível sincronizar a carteira.';
      return false;
    } finally {
      syncing.value = false;
    }
  }

  void _applyRemote(Map<String, dynamic> remote) {
    final revision = remote['revisao'] as int;
    final devices = remote['dispositivos'] as List<dynamic>;
    _data = CarteiraData.fromServer(devices, remote['grupos'] ?? []);
    _revision = revision;
    _syncObs();
  }

  Future<bool> signIn(String login, String password) => _openSession(
      '/suporte/entrar', {'login': login.trim(), 'senha': password}, login);

  Future<bool> signUp(String name, String email, String password) =>
      _openSession('/suporte/contas',
          {'nome': name.trim(), 'email': email.trim(), 'senha': password}, name);

  Future<bool> _openSession(
          String path, Map<String, dynamic> body, String fallbackName) =>
      _runSync(() async {
        final session = await _request('POST', path, body: body);
        final token = session['token'] as String;
        try {
          final remote = await _request('GET', '/suporte/carteira', token: token);
          final user = session['usuario'] as Map<String, dynamic>;
          _applyRemote(remote);
          _token = token;
          account.value = user['nome'] as String? ?? fallbackName;
          bind.setLocalFlutterOption(
              k: kOptionCarteiraSession,
              v: jsonEncode({'token': token, 'account': account.value}));
        } catch (_) {
          try {
            await _request('POST', '/suporte/sair', token: token);
          } catch (_) {
            // The unused session expires on the server.
          }
          rethrow;
        }
      });

  Future<void> refreshRemote() async {
    final token = _token;
    // The sync under way already brings the same data; an error line here would
    // push the list down and move the rows under the mouse.
    if (token == null || syncing.value) return;
    await _runSync(() async {
      _applyRemote(await _request('GET', '/suporte/carteira', token: token));
    });
  }

  Future<void> signOut() async {
    final token = _token;
    if (token == null) return;
    await _runSync(() async {
      _dropSession();
      await _request('POST', '/suporte/sair', token: token);
    });
  }

  Future<bool> _change(void Function(CarteiraData data) apply) async {
    ensureLoaded();
    final token = _token;
    if (token == null) {
      apply(_data);
      _syncObs();
      await _save();
      return true;
    }
    return _runSync(() async {
      final edited = CarteiraData.deserialize(_data.serialize());
      apply(edited);
      final result = await _request('PUT', '/suporte/carteira', token: token,
          body: {
            'revisao': _revision,
            'dispositivos': edited.peers.map((peer) => peer.toJson()).toList(),
            'grupos': edited.serverGroups,
          });
      _applyRemote(result);
    });
  }

  void ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    _local =
        CarteiraData.deserialize(bind.getLocalFlutterOption(k: kOptionCarteiraData));
    _data = _local;
    _restoreSession();
    if (_token != null) {
      // Never show this computer's wallet under the account name.
      _data = CarteiraData();
      refreshRemote();
    }
    _syncObs();
  }

  void _restoreSession() {
    try {
      final session =
          jsonDecode(bind.getLocalFlutterOption(k: kOptionCarteiraSession));
      if (session is Map &&
          session['token'] is String &&
          session['account'] is String) {
        _token = session['token'] as String;
        account.value = session['account'] as String;
      }
    } on FormatException {
      // An empty option means no saved session.
    }
  }

  /// Leaves the account on this computer and shows the local wallet again.
  void _dropSession() {
    _token = null;
    account.value = null;
    bind.setLocalFlutterOption(k: kOptionCarteiraSession, v: '');
    // Not ensureLoaded(): the option write is async, so it could read the
    // old session back.
    _data = _local;
    _syncObs();
  }

  /// Devices saved only on this computer that the signed-in account lacks.
  int get localOnlyCount => _token == null
      ? 0
      : _local.peers.where((p) => _data.peerById(p.id) == null).length;

  /// Adds the local-only devices to the account; the account wins on clashes.
  Future<bool> mergeLocalIntoAccount() => _change((data) {
        for (final p in _local.peers) {
          if (data.peerById(p.id) == null) {
            data.addPeer(p.id, p.alias, p.groupName);
          }
        }
        _local.createdGroups.forEach(data.addGroup);
        final assigned = data.networkSections.values.expand((names) => names).toSet();
        for (final entry in _local.networkSections.entries) {
          final members = data.networkSections.putIfAbsent(entry.key, () => {});
          members.addAll(entry.value.where(assigned.add));
        }
      });

  void _syncObs() {
    peers.value = List.of(_data.peers);
    groups.value = _data.groups;
    networkSections.assignAll({
      for (final entry in _data.networkSections.entries) entry.key: {...entry.value},
    });
    peersModel.peers = _data.peers.map(toViewPeer).toList();
  }

  /// Builds a view [Peer] for a wallet entry, merging the last known state
  /// from Recent/Favorites when available.
  Peer toViewPeer(CarteiraPeer cp) {
    final known = knownPeer(cp.id);
    final peer = known != null ? Peer.copy(known) : Peer.fromJson({'id': cp.id});
    peer.alias = cp.alias;
    return peer;
  }

  Future<void> _save() =>
      bind.setLocalFlutterOption(k: kOptionCarteiraData, v: _data.serialize());

  bool get hasAccount => _token != null;

  String? sectionOf(String network) => _data.sectionOf(network);

  bool groupExists(String path) {
    ensureLoaded();
    return _data.groupExists(path);
  }

  bool exceedsMaxGroupLength(String newPath, {String? oldPrefix}) {
    ensureLoaded();
    return _data.exceedsMaxGroupLength(newPath, oldPrefix: oldPrefix);
  }

  /// [newGroups] go in the same save, so a network or branch typed in the
  /// dialog is not lost to a second save running while the first one is.
  Future<bool> addPeer(String id, String alias, String groupName,
          {List<String> newGroups = const []}) =>
      _change((data) {
        newGroups.forEach(data.addGroup);
        data.addPeer(id, alias, groupName);
      });

  Future<bool> removePeer(String id) => _change((data) => data.removePeer(id));

  Future<bool> renamePeer(String id, String alias) =>
      _change((data) => data.peerById(id)?.alias = alias);

  Future<bool> moveToGroup(String id, String groupName,
          {List<String> newGroups = const []}) =>
      _change((data) {
        newGroups.forEach(data.addGroup);
        data.moveToGroup(id, groupName);
      });

  Future<bool> renameGroup(String oldName, String newName) =>
      _change((data) => data.renameGroup(oldName, newName));

  Future<bool> editNetwork(String oldName, String newName,
          {String? section, bool updateSection = false}) =>
      _change((data) => data.editNetwork(oldName, newName,
          section: section, updateSection: updateSection));

  Future<bool> editBranch(String oldPath, String newPath) =>
      _change((data) => data.editBranch(oldPath, newPath));

  Future<bool> addGroup(String path) => addGroups([path]);

  /// One save for all: while signed in, a second save during the first is dropped.
  Future<bool> addGroups(List<String> paths, {String? section}) =>
      _change((data) {
        paths.forEach(data.addGroup);
        if (section != null &&
            section.isNotEmpty &&
            data.networkSections.containsKey(section) &&
            paths.isNotEmpty) {
          final root = paths.first.split(carteiraGroupSeparator).first;
          for (final members in data.networkSections.values) {
            members.remove(root);
          }
          data.networkSections[section]!.add(root);
          data.addGroup(root);
        }
      });

  Future<bool> removeGroup(String path,
          {bool deleteDevices = false, String? moveDevicesTo}) =>
      _change((data) => data.removeGroup(path,
          deleteDevices: deleteDevices, moveDevicesTo: moveDevicesTo));

  Future<bool> saveNetworkSection(String name, Set<String> networks,
          {String? previous}) =>
      _change((data) =>
          data.saveNetworkSection(name, networks, previous: previous));

  Future<bool> removeNetworkSection(String name) =>
      _change((data) => data.networkSections.remove(name));

  bool get hasLocalSectionsToMerge {
    final assigned = _data.networkSections.values.expand((names) => names).toSet();
    return _local.networkSections.entries.any((entry) =>
        !_data.networkSections.containsKey(entry.key) ||
        entry.value.any((name) => !assigned.contains(name)));
  }

  bool contains(String id) {
    ensureLoaded();
    return _data.peerById(id) != null;
  }

  String groupOf(String id) {
    ensureLoaded();
    return _data.peerById(id)?.groupName ?? '';
  }

  /// Imports peers from Recent and Favorites that are not in the wallet yet,
  /// into the ungrouped bucket. Returns how many were imported, or -1 if sync failed.
  Future<int> importFromRecentAndFavorites() async {
    ensureLoaded();
    final ffi = parent?.target;
    if (ffi == null) return 0;
    final pending = <String, String>{};
    for (final model in [ffi.recentPeersModel, ffi.favoritePeersModel]) {
      for (final p in model.peers) {
        if (_data.peerById(p.id) == null) pending.putIfAbsent(p.id, () => p.alias);
      }
    }
    if (pending.isEmpty) return 0;
    final ok = await _change((data) {
      pending.forEach((id, alias) {
        if (data.peerById(id) == null) data.addPeer(id, alias, '');
      });
    });
    return ok ? pending.length : -1;
  }

  /// Last known peer (online state etc.) from Recent/Favorites, if present.
  Peer? knownPeer(String id) {
    final ffi = parent?.target;
    if (ffi == null) return null;
    for (final model in [ffi.recentPeersModel, ffi.favoritePeersModel]) {
      for (final p in model.peers) {
        if (p.id == id) return p;
      }
    }
    return null;
  }
}
