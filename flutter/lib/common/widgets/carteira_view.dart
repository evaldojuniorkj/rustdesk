import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/carteira_data.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../formatter/id_formatter.dart';
import 'carteira_group_picker.dart';
import 'carteira_section_dialog.dart';
import 'dialog.dart';
import 'peer_card.dart';
import 'peers_view.dart';

/// "Carteira" tab: client groups (Empresa / Filial) as a tree table.
class CarteiraPeersView extends BasePeersView {
  /// Also lists Recent sessions and Favorites on top (technician home).
  final bool showRecentAndFavorites;

  CarteiraPeersView(
      {Key? key, EdgeInsets? menuPadding, this.showRecentAndFavorites = false})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.carteira,
          peerCardBuilder: (Peer peer) => CarteiraPeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  @override
  Widget build(BuildContext context) {
    return _CarteiraBody(
        peerCardBuilder: peerCardBuilder,
        showRecentAndFavorites: showRecentAndFavorites);
  }
}

class _CarteiraBody extends StatefulWidget {
  final PeerCardBuilder peerCardBuilder;
  final bool showRecentAndFavorites;

  const _CarteiraBody(
      {Key? key,
      required this.peerCardBuilder,
      required this.showRecentAndFavorites})
      : super(key: key);

  @override
  State<_CarteiraBody> createState() => _CarteiraBodyState();
}

class _CarteiraBodyState extends State<_CarteiraBody> {
  static const _queryInterval = Duration(seconds: 20);
  static final _addressCharacters = RegExp(r'[@:.,/\\]');
  Timer? _onlineTimer;
  late final Worker _watchWalletIds;
  late final _presenceHandler = 'carteira-presence-$hashCode';
  Set<String> _queriedIds = {};
  final _presence = <String, ({bool online, int tick})>{};
  // Network and branch folders start closed. A click opens that folder.
  // Ungrouped peers and recent/favorite sections start open.
  final _toggledPaths = <String>{};
  final _closedSections = <String?>{};

  @override
  void initState() {
    super.initState();
    final model = gFFI.carteiraModel;
    model.ensureLoaded();
    model.refreshRemote();
    platformFFI.registerEventHandler(
        'callback_query_onlines', _presenceHandler, _receivePresence);
    _watchWalletIds = ever(model.peers, (_) => _queryNewIds());
    gFFI.recentPeersModel.addListener(_queryNewIds);
    gFFI.favoritePeersModel.addListener(_queryNewIds);
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    _queryNewIds();
    _onlineTimer = Timer.periodic(_queryInterval, (timer) {
      final previous = _presence.length;
      _presence.removeWhere((_, state) => timer.tick - state.tick > 1);
      if (_presence.length != previous) setState(() {});
      _queryOnlines(refresh: true);
    });
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    _watchWalletIds.dispose();
    gFFI.recentPeersModel.removeListener(_queryNewIds);
    gFFI.favoritePeersModel.removeListener(_queryNewIds);
    platformFFI.unregisterEventHandler(
        'callback_query_onlines', _presenceHandler);
    super.dispose();
  }

  // The rendezvous service accepts registered IDs. The suffix only selects
  // relay routing for a connection; addresses and foreign-server IDs cannot
  // be resolved by the current server's presence query.
  String? _presenceId(String savedId) {
    var id = trimID(savedId);
    if (id.endsWith('/r') || id.endsWith(r'\r')) {
      id = id.substring(0, id.length - 2);
    }
    return id.isEmpty || id.contains(_addressCharacters) ? null : id;
  }

  bool? _isOnline(String id) => _presence[_presenceId(id)]?.online;

  void _queryNewIds() => _queryOnlines(refresh: false);

  void _queryOnlines({required bool refresh}) {
    final ids = {
      ...gFFI.carteiraModel.peers.map((p) => p.id),
      if (widget.showRecentAndFavorites) ...[
        ...gFFI.recentPeersModel.peers.map((p) => p.id),
        ...gFFI.favoritePeersModel.peers.map((p) => p.id),
      ],
    }.map(_presenceId).whereType<String>().toSet();
    final request = refresh ? ids : ids.difference(_queriedIds);
    _queriedIds = ids;
    _presence.removeWhere((id, _) => !ids.contains(id));
    if (request.isNotEmpty) {
      bind.queryOnlines(ids: request.toList(growable: false));
    }
  }

  Future<void> _receivePresence(Map<String, dynamic> event) async {
    bool changed = false;
    void update(String field, bool online) {
      // Older cores also put transport failures in "offlines".
      final confirmed = event['confirmed'] == 'true' ||
          (event['confirmed'] == null && online);
      for (final id in (event[field] as String).split(',')) {
        if (!_queriedIds.contains(id)) continue;
        final previous = _presence[id]?.online;
        if (confirmed) {
          _presence[id] = (online: online, tick: _onlineTimer?.tick ?? 0);
        } else {
          _presence.remove(id);
        }
        if (previous != _presence[id]?.online) changed = true;
      }
    }
    update('onlines', true);
    update('offlines', false);
    if (changed) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final model = gFFI.carteiraModel;
    // LayoutBuilder stays outside Obx so every observable is read in Obx scope.
    Widget body() => LayoutBuilder(
      builder: (context, constraints) => ChangeNotifierProvider<Peers>.value(
        value: model.peersModel,
        child: Consumer<Peers>(builder: (context, peersModel, child) {
          return Obx(() {
            final viewPeers = {for (final p in peersModel.peers) p.id: p};
            final search = peerSearchText.value.trim().toLowerCase();
            bool hit(CarteiraPeer p) =>
                search.isEmpty ||
                p.id.toLowerCase().contains(search) ||
                p.alias.toLowerCase().contains(search) ||
                p.groupName.toLowerCase().contains(search);
            final groups = <String, Set<String>>{};
            for (final group in model.groups) {
              var parent = '';
              for (final part in group.split(carteiraGroupSeparator)) {
                final path = parent.isEmpty
                    ? part
                    : '$parent$carteiraGroupSeparator$part';
                groups.putIfAbsent(parent, () => {}).add(path);
                parent = path;
              }
            }
            final compact = constraints.maxWidth < 720;
            final busy = model.syncing.value;
            final rows = <Widget>[];
            // '' is the ungrouped bucket; it is also the root key of [groups].
            void addGroup(String path, int depth, {bool showAll = false}) {
              final members = model.peers
                  .where((peer) => carteiraGroupContains(path, peer.groupName))
                  .toList();
              // An empty network or branch still shows, unless a search hides it.
              final emptyShown = members.isEmpty &&
                  path.isNotEmpty &&
                  (showAll || search.isEmpty || path.toLowerCase().contains(search));
              if (!showAll && !members.any(hit) && !emptyShown) return;
              final toggled = _toggledPaths.contains(path);
              final open =
                  search.isNotEmpty || (path.isEmpty ? !toggled : toggled);
              rows.add(_groupRow(path, depth, members, open, busy));
              if (!open) return;
              if (path.isNotEmpty) {
                for (final child in groups[path] ?? const <String>{}) {
                  addGroup(child, depth + 1, showAll: showAll);
                }
              }
              for (final peer in model.peers) {
                if (peer.groupName == path && (showAll || hit(peer))) {
                  rows.add(_peerRow(viewPeers[peer.id] ?? model.toViewPeer(peer),
                      depth + 1, compact));
                }
              }
            }

            if (widget.showRecentAndFavorites) {
              bool hitPeer(Peer p) =>
                  search.isEmpty ||
                  p.id.toLowerCase().contains(search) ||
                  p.alias.toLowerCase().contains(search) ||
                  p.hostname.toLowerCase().contains(search);
              // Section keys start with \u0001 so they never clash with a
              // group path in [_toggledPaths].
              void addSection(String key, String label, IconData icon,
                  List<Peer> peers, PeerTabIndex tab) {
                final matches = peers.where(hitPeer).toList();
                if (matches.isEmpty) return;
                final open = search.isNotEmpty || !_toggledPaths.contains(key);
                rows.add(_sectionHeader(
                  label: label,
                  icon: icon,
                  ids: peers.map((p) => p.id),
                  open: open,
                  onToggle: () => _togglePath(key),
                ));
                if (!open) return;
                for (final peer in matches) {
                  rows.add(_peerRow(peer, 1, compact, tab: tab));
                }
              }

              addSection('\u0001recent', translate('Recent sessions'),
                  Icons.access_time, gFFI.recentPeersModel.peers,
                  PeerTabIndex.recent);
              addSection('\u0001fav', translate('Favorites'),
                  Icons.star_border, gFFI.favoritePeersModel.peers,
                  PeerTabIndex.fav);
            }
            final roots = groups[''] ?? const <String>{};
            if (widget.showRecentAndFavorites && model.networkSections.isNotEmpty) {
              final idsByNetwork = <String, List<String>>{};
              for (final peer in model.peers) {
                final root = peer.groupName.split(carteiraGroupSeparator).first;
                (idsByNetwork[root] ??= []).add(peer.id);
              }

              void addNetworkSection(String? name, Iterable<String> networks) {
                final label = name ?? 'Redes sem grupo';
                final matchesTitle = search.isNotEmpty && label.toLowerCase().contains(search);
                final open = search.isNotEmpty || !_closedSections.contains(name);
                final start = rows.length;
                if (open) {
                  for (final network in networks) {
                    addGroup(network, 1, showAll: matchesTitle);
                  }
                }
                if (search.isNotEmpty && !matchesTitle && start == rows.length) return;
                rows.insert(
                  start,
                  _sectionHeader(
                    label: label,
                    icon: Icons.hub_outlined,
                    ids: networks.expand(
                        (root) => idsByNetwork[root] ?? const <String>[]),
                    open: open,
                    onToggle: () => setState(() {
                      if (!_closedSections.remove(name)) _closedSections.add(name);
                    }),
                    trailing: name == null
                        ? null
                        : IconButton(
                            tooltip: 'Editar grupo de redes',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: busy ? null : () => _editSection(name),
                          ),
                  ),
                );
              }
              final sections = model.networkSections.keys.toList()..sort();
              for (final name in sections) {
                addNetworkSection(name, roots.where(model.networkSections[name]!.contains));
              }
              final assigned = model.networkSections.values.expand((members) => members).toSet();
              final others = roots.where((network) => !assigned.contains(network));
              if (others.isNotEmpty) addNetworkSection(null, others);
            } else {
              for (final group in roots) {
                addGroup(group, 0);
              }
            }
            addGroup('', 0);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (kStartXDevEdition == 'technician') _buildAccount(),
                      _buildActions(context, busy),
                      _headerRow(compact),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      if (rows.isEmpty)
                        Center(
                          child: Text(busy && model.hasAccount
                              ? 'Carregando carteira…'
                              : translate('Empty')),
                        ).paddingAll(24)
                      else
                        ...rows,
                    ],
                  ),
                ),
              ],
            );
          });
        }),
      ),
    );
    if (!widget.showRecentAndFavorites) return body();
    return ListenableBuilder(
      listenable:
          Listenable.merge([gFFI.recentPeersModel, gFFI.favoritePeersModel]),
      builder: (context, _) => body(),
    );
  }

  Color _muted() =>
      (Theme.of(context).textTheme.bodyMedium?.color ?? Colors.grey)
          .withOpacity(0.65);

  Color _brandAccent() => Theme.of(context).brightness == Brightness.dark
      ? MyTheme.brandLight
      : MyTheme.brandMid;

  BoxDecoration _rowLine() => BoxDecoration(
      border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)));

  Widget _pill(String text, Color color, {bool dot = false, IconData? icon}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ] else if (dot)
            Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          Flexible(
            child: Text(text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color)),
          ),
        ]),
      );

  Widget _cells(bool compact, Widget name, Widget id, Widget status,
      Widget platform, Widget actions) {
    Widget cell(double width, Widget child) => SizedBox(
        width: width,
        child: Align(alignment: Alignment.centerLeft, child: child));
    return Row(children: [
      Expanded(child: name),
      if (!compact) cell(140, id),
      cell(compact ? 28 : 138, status),
      if (!compact) cell(140, platform),
      SizedBox(
          width: compact ? 48 : 170,
          child: Align(alignment: Alignment.centerRight, child: actions)),
    ]);
  }

  Widget _headerRow(bool compact) {
    final style = TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
        color: _muted());
    Text label(String text) => Text(text.toUpperCase(), style: style);
    return Container(
      height: 36,
      decoration: _rowLine(),
      child: _cells(compact, label(translate('Name')).paddingOnly(left: 8),
          label('ID'),
          compact ? const SizedBox() : label(translate('Status')),
          label(translate('Platform')),
          const SizedBox()),
    );
  }

  void _togglePath(String path) => setState(() {
        if (!_toggledPaths.remove(path)) _toggledPaths.add(path);
      });

  void _migrateToggledPaths(String oldPrefix, String newPrefix) {
    final moved = <String>{};
    for (final p in _toggledPaths) {
      moved.add(carteiraGroupContains(oldPrefix, p)
          ? newPrefix + p.substring(oldPrefix.length)
          : p);
    }
    setState(() {
      _toggledPaths
        ..clear()
        ..addAll(moved);
    });
  }

  Widget _sectionHeader({
    required String label,
    required IconData icon,
    required Iterable<String> ids,
    required bool open,
    required VoidCallback onToggle,
    int depth = 0,
    Color? backgroundColor,
    Widget? trailing,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    final states = ids.map(_isOnline).toList();
    final total = states.length;
    final known = states.whereType<bool>().length;
    final online = states.where((state) => state == true).length;
    final summary = switch (known) {
      _ when total == 0 => 'vazia',
      0 => '—/$total online',
      _ when known == total => '$online/$total online',
      _ => '$online online',
    };
    return Material(
      color: backgroundColor ?? primary.withOpacity(0.06),
      child: InkWell(
        onTap: onToggle,
        child: Container(
          height: 40,
          padding: EdgeInsets.only(left: depth * 24.0),
          decoration: _rowLine(),
          child: Row(children: [
            IconButton(
              tooltip: label,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: onToggle,
              icon: AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: const Duration(milliseconds: 180),
                child: const Icon(Icons.chevron_right),
              ),
            ),
            Icon(icon, size: 18, color: _brandAccent()),
            const SizedBox(width: 8),
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                if (known < total)
                  Tooltip(
                    message: '${total - known} sem confirmação',
                    child: _pill(summary, known == 0 ? _muted() : _brandAccent()),
                  )
                else
                  _pill(summary, total == 0 ? _muted() : _brandAccent()),
              ]),
            ),
            if (trailing != null) trailing,
          ]),
        ),
      ),
    );
  }

  Widget _groupRow(String path, int depth, List<CarteiraPeer> members,
      bool open, bool busy) {
    final primary = Theme.of(context).colorScheme.primary;
    final isBranch = path.contains(carteiraGroupSeparator);
    final icon = path.isEmpty
        ? Icons.inbox_outlined
        : isBranch
            ? Icons.storefront_outlined
            : Icons.business_outlined;
    final row = _sectionHeader(
      label: path.isEmpty
          ? 'Sem rede'
          : path.split(carteiraGroupSeparator).last,
      icon: icon,
      ids: members.map((peer) => peer.id),
      depth: depth,
      open: open,
      backgroundColor: isBranch ? primary.withOpacity(0.025) : null,
      onToggle: () => _togglePath(path),
      trailing: path.isEmpty ? null : _groupMenu(path, members.length, busy),
    );
    return DragTarget<String>(
      onAcceptWithDetails: (details) => _dropOnGroup(path, details.data),
      builder: (context, candidates, _) => candidates.isEmpty
          ? row
          : Container(
              foregroundDecoration: BoxDecoration(
                  color: primary.withOpacity(0.12),
                  border: Border.all(color: primary, width: 2)),
              child: row),
    );
  }

  Widget _groupMenu(String path, int total, bool busy) {
    final isBranch = path.contains(carteiraGroupSeparator);
    final errorColor = Theme.of(context).colorScheme.error;
    PopupMenuItem<String> entry(String value, IconData icon, String label,
            {Color? color}) =>
        PopupMenuItem<String>(
          value: value,
          child: Row(children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Flexible(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: color == null ? null : TextStyle(color: color)),
            ),
          ]),
        );
    return PopupMenuButton<String>(
      tooltip: 'Opções do grupo',
      enabled: !busy,
      iconSize: 18,
      icon: const Icon(Icons.more_vert),
      onSelected: (choice) {
        switch (choice) {
          case 'dispositivo':
            _addDeviceDialog(context, initialGroup: path);
          case 'filial':
            _newGroupDialog(context, parent: path);
          case 'editar':
            _editGroupDialog(context, path);
          case 'excluir':
            _deleteGroupDialog(context, path, total);
        }
      },
      itemBuilder: (_) => [
        entry('dispositivo', Icons.add, 'Adicionar dispositivo aqui'),
        // Two levels only: network / branch.
        if (!isBranch)
          entry('filial', Icons.create_new_folder_outlined, 'Nova filial'),
        entry('editar', Icons.edit_outlined,
            isBranch ? 'Editar filial' : 'Editar rede'),
        const PopupMenuDivider(),
        entry('excluir', Icons.delete_outline, 'Excluir', color: errorColor),
      ],
    );
  }

  /// A new network with its branches, or (with [parent]) more branches for it.
  void _newGroupDialog(BuildContext context, {String parent = ''}) {
    final model = gFFI.carteiraModel;
    final network = TextEditingController();
    final branches = [TextEditingController()];
    final sections = model.networkSections.keys.toList()..sort();
    var selectedSection = '';
    var saving = false;
    String? error;
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> submit() async {
        if (saving) return;
        final root =
            parent.isEmpty ? cleanCarteiraSegment(network.text) : parent;
        if (root.isEmpty) {
          setState(() => error = 'Informe o nome da rede.');
          return;
        }
        final names = branches
            .map((c) => cleanCarteiraSegment(c.text))
            .where((b) => b.isNotEmpty)
            .toSet();
        if (parent.isNotEmpty && names.isEmpty) {
          setState(() => error = 'Informe pelo menos uma filial.');
          return;
        }
        final paths = [
          if (parent.isEmpty) root,
          for (final b in names) '$root$carteiraGroupSeparator$b',
        ];
        if (paths.any((p) => p.runes.length > carteiraMaxGroupRunes)) {
          setState(() => error =
              'O nome da rede/filial excede $carteiraMaxGroupRunes caracteres.');
          return;
        }
        setState(() {
          saving = true;
          error = null;
        });
        final ok = await model.addGroups(paths,
            section: parent.isEmpty && selectedSection.isNotEmpty
                ? selectedSection
                : null);
        if (ok) {
          close();
        } else {
          setState(() {
            saving = false;
            error = model.syncError.value ?? 'Não foi possível salvar.';
          });
        }
      }

      return CustomAlertDialog(
        title: Text(parent.isEmpty ? 'Nova rede' : 'Novas filiais em $parent'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              // The floating label sits on the top border: without a gap it
              // covers the field above.
              spacing: 16,
              children: [
                if (parent.isEmpty)
                  TextField(
                    controller: network,
                    autofocus: true,
                    enabled: !saving,
                    decoration: const InputDecoration(labelText: 'Nome da rede'),
                  ),
                if (parent.isEmpty &&
                    widget.showRecentAndFavorites &&
                    sections.isNotEmpty)
                  DropdownMenu<String>(
                    initialSelection: selectedSection,
                    selectOnly: true,
                    menuHeight: 260,
                    expandedInsets: EdgeInsets.zero,
                    inputDecorationTheme: Theme.of(context).inputDecorationTheme,
                    label: const Text('Grupo de redes'),
                    dropdownMenuEntries: [
                      const DropdownMenuEntry(
                          value: '', label: 'Redes sem grupo'),
                      for (final s in sections)
                        DropdownMenuEntry(value: s, label: s),
                    ],
                    onSelected: saving
                        ? null
                        : (v) => setState(() => selectedSection = v ?? ''),
                  ),
                for (final (i, branch) in branches.indexed)
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: branch,
                        autofocus: parent.isNotEmpty && i == 0,
                        enabled: !saving,
                        decoration: InputDecoration(labelText: 'Filial ${i + 1}'),
                      ),
                    ),
                    if (branches.length > 1)
                      IconButton(
                        tooltip: 'Tirar esta filial',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: saving
                            ? null
                            : () => setState(() => branches.removeAt(i)),
                      ),
                  ]),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () =>
                          setState(() => branches.add(TextEditingController())),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Adicionar filial'),
                ),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13)),
              ],
            ),
          ),
        ),
        actions: [
          dialogButton('Cancel',
              onPressed: saving ? () {} : close, isOutline: true),
          dialogButton('OK', onPressed: saving ? () {} : submit),
        ],
        onSubmit: saving ? null : submit,
        onCancel: saving ? null : close,
      );
    });
  }

  /// A device dropped on a group moves there, or joins the wallet in it.
  void _dropOnGroup(String path, String id) {
    final model = gFFI.carteiraModel;
    if (model.syncing.value) return;
    if (!model.contains(id)) {
      model.addPeer(id, model.knownPeer(id)?.alias ?? '', path);
    } else if (model.groupOf(id) != path) {
      model.moveToGroup(id, path);
    }
  }

  Widget _peerRow(Peer peer, int depth, bool compact,
      {PeerTabIndex tab = PeerTabIndex.carteira}) {
    final muted = _muted();
    final host =
        [peer.username, peer.hostname].where((s) => s.isNotEmpty).join('@');
    final detail = compact ? formatID(peer.id) : host;
    void connect() => connectInPeerTab(context, peer, tab);
    BasePeerCard card() => switch (tab) {
          PeerTabIndex.recent => RecentPeerCard(peer: peer),
          PeerTabIndex.fav => FavoritePeerCard(peer: peer),
          _ => CarteiraPeerCard(peer: peer),
        };
    final more = Builder(
      builder: (button) => IconButton(
        tooltip: translate('More'),
        iconSize: 18,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.more_vert),
        onPressed: () {
          final box = button.findRenderObject() as RenderBox;
          final pos = box.localToGlobal(box.size.bottomCenter(Offset.zero));
          showPeerCardMenu(context, card(),
              RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy));
        },
      ),
    );
    final online = _isOnline(peer.id);
    final status = switch (online) {
      true => 'Online',
      false => 'Offline',
      null => 'Sem confirmação',
    };
    final statusColor = online == true ? Colors.green : muted;
    final name = peer.alias.isEmpty ? formatID(peer.id) : peer.alias;
    final nameCell = Row(children: [
      SizedBox(width: depth * 24.0 + 18),
      Icon(Icons.drag_indicator, size: 14, color: muted.withOpacity(0.45)),
      const SizedBox(width: 4),
      Icon(Icons.desktop_windows_outlined, size: 18, color: muted),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w500)),
            if (detail.isNotEmpty)
              Text(detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: muted)),
          ],
        ),
      ),
    ]);
    final feedback = Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.desktop_windows_outlined, size: 16),
            const SizedBox(width: 8),
            Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ),
    );
    final dragging = Opacity(opacity: 0.4, child: nameCell);
    // Only the name cell drags: with a mouse any 1 px move starts a drag, which
    // would swallow clicks on Connect and ⋮. Touch needs a long press so a
    // plain drag keeps scrolling the list.
    final draggableName = isMobile
        ? LongPressDraggable<String>(
            data: peer.id,
            feedback: feedback,
            childWhenDragging: dragging,
            child: nameCell)
        : MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Draggable<String>(
                data: peer.id,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: feedback,
                childWhenDragging: dragging,
                child: nameCell),
          );
    return InkWell(
      // Same as the peer card: a tap connects on mobile.
      onTap: isMobile ? connect : null,
      onDoubleTap: connect,
      child: Container(
        height: 44,
        decoration: _rowLine(),
        child: _cells(
          compact,
          draggableName,
          Text(formatID(peer.id)),
          compact
              ? Tooltip(
                  message: status,
                  child: online == null
                      ? Icon(Icons.help_outline, size: 13, color: muted)
                      : Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                              color: statusColor, shape: BoxShape.circle)),
                )
              : online == null
                  ? _pill(status, statusColor, icon: Icons.help_outline)
                  : _pill(status, statusColor, dot: true),
          peer.platform.isEmpty
              ? const Text('—')
              : Row(children: [
                  // The platform SVGs are white, drawn for the colored card tile.
                  ColorFiltered(
                      colorFilter: ColorFilter.mode(muted, BlendMode.srcIn),
                      child: getPlatformImage(peer.platform, size: 16)),
                  const SizedBox(width: 6),
                  Flexible(
                      child: Text(peer.platform,
                          overflow: TextOverflow.ellipsis)),
                ]),
          // Compact rows keep only ⋮; its menu already has Connect.
          compact
              ? more
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  TextButton(
                    onPressed: connect,
                    style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10)),
                    child: Text(translate('Connect'),
                        overflow: TextOverflow.ellipsis),
                  ),
                  more,
                ]),
        ),
      ),
    );
  }

  Widget _buildAccount() {
    final model = gFFI.carteiraModel;
    final account = model.account.value;
    final busy = model.syncing.value;
    final error = model.syncError.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (account == null)
              TextButton.icon(
                onPressed: busy ? null : _showStartXLogin,
                icon: const Icon(Icons.person_outline),
                label: const Text('Entrar na conta'),
              )
            else ...[
              Text(account),
              TextButton(
                onPressed: busy ? null : model.refreshRemote,
                child: const Text('Atualizar carteira'),
              ),
              TextButton(
                onPressed: busy ? null : model.signOut,
                child: const Text('Sair'),
              ),
            ],
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(error,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13)),
                if (account != null)
                  TextButton(
                    onPressed: busy ? null : model.refreshRemote,
                    style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact),
                    child: const Text('Atualizar agora'),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  void _showStartXLogin() {
    showDialog<void>(
      context: context,
      builder: (_) => const _StartXLoginDialog(),
    );
  }

  void _editSection([String? name]) {
    showDialog<void>(
      context: context,
      builder: (_) => CarteiraSectionDialog(model: gFFI.carteiraModel, previous: name),
    );
  }

  Widget _buildActions(BuildContext context, bool busy) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (widget.showRecentAndFavorites)
          OutlinedButton.icon(
            onPressed: busy ? null : () => _editSection(),
            icon: const Icon(Icons.hub_outlined, size: 18),
            label: const Text('Novo grupo de redes'),
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _newGroupDialog(context),
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: const Text('Nova rede'),
        ),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _addDeviceDialog(context),
          icon: const Icon(Icons.add, size: 18),
          label: Text(translate('Add device')),
        ),
        TextButton.icon(
          onPressed: busy
              ? null
              : () async {
                  final n =
                      await gFFI.carteiraModel.importFromRecentAndFavorites();
                  if (n >= 0) {
                    showToast('${translate('Import from recent sessions')}: $n');
                  }
                },
          icon: const Icon(Icons.download, size: 18),
          label: Text(translate('Import from recent sessions')),
        ),
      ],
    ).paddingOnly(top: 4, bottom: 12);
  }

  void _addDeviceDialog(BuildContext context, {String? initialGroup}) {
    final model = gFFI.carteiraModel;
    final id = TextEditingController();
    final alias = TextEditingController();
    final groups = model.groups.toList();
    final choice = CarteiraGroupChoice(groups, current: initialGroup);
    var saving = false;
    String? error;
    String? overwriteId;
    gFFI.dialogManager.show((setState, close, context) {
      Future<void> submit() async {
        if (saving) return;
        final idText = trimID(id.text);
        if (idText.isEmpty) {
          setState(() => error = 'Informe o ID do dispositivo.');
          return;
        }
        final problem = choice.validate();
        if (problem != null) {
          setState(() => error = problem);
          return;
        }
        if (model.contains(idText) && overwriteId != idText) {
          final current = model.groupOf(idText);
          final where = current.isEmpty ? 'Sem rede' : current;
          setState(() {
            overwriteId = idText;
            error =
                'O ID ${formatID(idText)} já está na carteira ($where). Clique em Atualizar para substituir/mover.';
          });
          return;
        }
        setState(() {
          saving = true;
          error = null;
        });
        final ok = await model.addPeer(idText, alias.text.trim(), choice.path,
            newGroups: choice.newGroups);
        if (ok) {
          close();
        } else {
          setState(() {
            saving = false;
            error = model.syncError.value ?? 'Não foi possível salvar.';
          });
        }
      }

      return CustomAlertDialog(
        title: Text(translate('Add device')),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                TextField(
                  controller: id,
                  autofocus: true,
                  enabled: !saving,
                  onChanged: (_) {
                    if (overwriteId != null || error != null) {
                      setState(() {
                        overwriteId = null;
                        error = null;
                      });
                    }
                  },
                  decoration: const InputDecoration(
                      labelText: 'ID', hintText: 'Ex.: 318 204 557'),
                ),
                TextField(
                  controller: alias,
                  enabled: !saving,
                  decoration: InputDecoration(labelText: translate('Alias')),
                ),
                CarteiraGroupPicker(choice: choice, groups: groups),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13)),
              ],
            ),
          ),
        ),
        actions: [
          dialogButton('Cancel',
              onPressed: saving ? () {} : close, isOutline: true),
          dialogButton(overwriteId != null ? 'Atualizar' : 'OK',
              onPressed: saving ? () {} : submit),
        ],
        onSubmit: saving ? null : submit,
        onCancel: saving ? null : close,
      );
    });
  }

  /// Dedicated dialog to edit a network (name + section) or a branch (name +
  /// parent network, allowing moving a branch between networks or promoting it).
  void _editGroupDialog(BuildContext context, String path) {
    const promoteToRoot = '\u0000promote';
    final model = gFFI.carteiraModel;
    final isBranch = path.contains(carteiraGroupSeparator);
    final parts = path.split(carteiraGroupSeparator);
    final oldNetwork = parts.first;
    final oldBranch =
        isBranch ? parts.sublist(1).join(carteiraGroupSeparator) : '';
    final nameController =
        TextEditingController(text: isBranch ? oldBranch : oldNetwork);
    final sections = model.networkSections.keys.toList()..sort();
    final initialSection = isBranch ? '' : (model.sectionOf(oldNetwork) ?? '');
    var selectedSection = initialSection;
    final networks = carteiraNetworks(model.groups);
    var selectedNetwork = oldNetwork;
    var saving = false;
    String? error;
    String? confirmMergeTarget;

    gFFI.dialogManager.show((setState, close, context) {
      Future<void> submit() async {
        if (saving) return;
        final cleaned = cleanCarteiraSegment(nameController.text);
        if (cleaned.isEmpty) {
          setState(() => error = isBranch
              ? 'Informe o nome da filial.'
              : 'Informe o nome da rede.');
          return;
        }
        final targetPath = !isBranch
            ? cleaned
            : selectedNetwork == promoteToRoot
                ? cleaned
                : '$selectedNetwork$carteiraGroupSeparator$cleaned';

        if (model.exceedsMaxGroupLength(targetPath, oldPrefix: path)) {
          setState(() => error =
              'O caminho resultante excede $carteiraMaxGroupRunes caracteres.');
          return;
        }

        final sectionChanged = !isBranch &&
            widget.showRecentAndFavorites &&
            sections.isNotEmpty &&
            selectedSection != initialSection;
        if (targetPath == path && !sectionChanged) {
          close();
          return;
        }

        if (targetPath != path &&
            model.groupExists(targetPath) &&
            confirmMergeTarget != targetPath) {
          setState(() {
            confirmMergeTarget = targetPath;
            error = isBranch
                ? 'Já existe "$targetPath". Clique em Unificar para juntar os dispositivos nela.'
                : 'Já existe a rede "$targetPath". Clique em Unificar para juntar as filiais e dispositivos nela.';
          });
          return;
        }

        setState(() {
          saving = true;
          error = null;
        });
        final ok = isBranch
            ? await model.editBranch(path, targetPath)
            : await model.editNetwork(oldNetwork, cleaned,
                section: selectedSection, updateSection: sectionChanged);
        if (ok) {
          if (targetPath != path) {
            _migrateToggledPaths(path, targetPath);
            if (isBranch && selectedNetwork != promoteToRoot) {
              setState(() => _toggledPaths.add(selectedNetwork));
            }
          }
          close();
        } else {
          setState(() {
            saving = false;
            error = model.syncError.value ?? 'Não foi possível salvar.';
          });
        }
      }

      return CustomAlertDialog(
        title: Text(isBranch ? 'Editar filial' : 'Editar rede'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                if (isBranch)
                  DropdownMenu<String>(
                    key: const Key('editar-filial-rede'),
                    initialSelection: selectedNetwork,
                    selectOnly: true,
                    menuHeight: 260,
                    expandedInsets: EdgeInsets.zero,
                    inputDecorationTheme: Theme.of(context).inputDecorationTheme,
                    label: const Text('Rede'),
                    dropdownMenuEntries: [
                      for (final n in networks)
                        DropdownMenuEntry(value: n, label: n),
                      const DropdownMenuEntry(
                          value: promoteToRoot,
                          label: 'Promover para rede independente'),
                    ],
                    onSelected: saving
                        ? null
                        : (v) => setState(() {
                              selectedNetwork = v ?? oldNetwork;
                              confirmMergeTarget = null;
                              error = null;
                            }),
                  ),
                TextField(
                  controller: nameController,
                  autofocus: true,
                  enabled: !saving,
                  onChanged: (_) {
                    if (confirmMergeTarget != null || error != null) {
                      setState(() {
                        confirmMergeTarget = null;
                        error = null;
                      });
                    }
                  },
                  decoration: InputDecoration(
                      labelText: isBranch ? 'Nome da filial' : 'Nome da rede'),
                ),
                if (!isBranch &&
                    widget.showRecentAndFavorites &&
                    sections.isNotEmpty)
                  DropdownMenu<String>(
                    key: const Key('editar-rede-secao'),
                    initialSelection: selectedSection,
                    selectOnly: true,
                    menuHeight: 260,
                    expandedInsets: EdgeInsets.zero,
                    inputDecorationTheme: Theme.of(context).inputDecorationTheme,
                    label: const Text('Grupo de redes'),
                    dropdownMenuEntries: [
                      const DropdownMenuEntry(
                          value: '', label: 'Redes sem grupo'),
                      for (final s in sections)
                        DropdownMenuEntry(value: s, label: s),
                    ],
                    onSelected: saving
                        ? null
                        : (v) => setState(() => selectedSection = v ?? ''),
                  ),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13)),
              ],
            ),
          ),
        ),
        actions: [
          dialogButton('Cancel',
              onPressed: saving ? () {} : close, isOutline: true),
          dialogButton(confirmMergeTarget != null ? 'Unificar' : 'Salvar',
              onPressed: saving ? () {} : submit),
        ],
        onSubmit: saving ? null : submit,
        onCancel: saving ? null : close,
      );
    });
  }

  /// Confirms deleting a network or branch; when devices are inside, lets the
  /// technician choose whether to move them out or remove them in one atomic save.
  void _deleteGroupDialog(BuildContext context, String path, int total) {
    final model = gFFI.carteiraModel;
    final isBranch = path.contains(carteiraGroupSeparator);
    final label = path.split(carteiraGroupSeparator).last;
    final parentNetwork =
        isBranch ? path.split(carteiraGroupSeparator).first : '';
    final subBranches = isBranch
        ? 0
        : model.groups
            .where((g) => g != path && carteiraGroupContains(path, g))
            .length;
    // Mode: 'parent' (branch only), 'ungroup', or 'delete'
    var mode = isBranch ? 'parent' : 'ungroup';
    var saving = false;
    String? error;

    gFFI.dialogManager.show((setState, close, context) {
      Future<void> submit() async {
        if (saving) return;
        setState(() {
          saving = true;
          error = null;
        });
        final ok = total == 0
            ? await model.removeGroup(path)
            : mode == 'delete'
                ? await model.removeGroup(path, deleteDevices: true)
                : await model.removeGroup(path,
                    moveDevicesTo: mode == 'parent' ? parentNetwork : '');
        if (ok) {
          close();
        } else {
          setState(() {
            saving = false;
            error = model.syncError.value ?? 'Não foi possível excluir.';
          });
        }
      }

      return CustomAlertDialog(
        title: Text(isBranch ? 'Excluir filial "$label"?' : 'Excluir rede "$label"?'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (total == 0)
                Text(subBranches > 0
                    ? 'Esta rede está sem dispositivos, mas possui $subBranches filial(is) vazia(s) que também serão removidas.'
                    : isBranch
                        ? 'A filial vazia será removida da carteira.'
                        : 'A rede vazia será removida da carteira.')
              else ...[
                Text(
                    '$total dispositivo(s) estão nesta ${isBranch ? 'filial' : 'rede'}. O que deseja fazer com eles?'),
                if (isBranch)
                  RadioListTile<String>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: 'parent',
                    groupValue: mode,
                    onChanged:
                        saving ? null : (v) => setState(() => mode = v!),
                    title: Text('Mover para a rede "$parentNetwork" e excluir'),
                  ),
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: 'ungroup',
                  groupValue: mode,
                  onChanged: saving ? null : (v) => setState(() => mode = v!),
                  title: const Text('Mover para "Sem rede" e excluir'),
                ),
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: 'delete',
                  groupValue: mode,
                  onChanged: saving ? null : (v) => setState(() => mode = v!),
                  title: Text(
                    'Excluir e remover os $total dispositivo(s) da carteira',
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ],
              if (error != null)
                Text(error!,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13)),
            ],
          ),
        ),
        actions: [
          dialogButton('Cancel',
              onPressed: saving ? () {} : close, isOutline: true),
          dialogButton('Excluir', onPressed: saving ? () {} : submit),
        ],
        onSubmit: saving ? null : submit,
        onCancel: saving ? null : close,
      );
    });
  }
}

/// Asks once, right after login, to send this computer's devices to the account.
void _askMergeLocal() {
  final model = gFFI.carteiraModel;
  final count = model.localOnlyCount;
  gFFI.dialogManager.show((setState, close, context) {
    submit() {
      model.mergeLocalIntoAccount();
      close();
    }

    return CustomAlertDialog(
      title: const Text('Levar esta carteira para a conta?'),
      content: Text(model.hasLocalSectionsToMerge
          ? 'Enviar os dispositivos e os grupos de redes deste computador para a carteira da conta?'
          : count == 1
          ? '1 dispositivo está salvo só neste computador. Envie para a conta e ele aparece em todos os computadores em que você entrar.'
          : '$count dispositivos estão salvos só neste computador. Envie para a conta e eles aparecem em todos os computadores em que você entrar.'),
      actions: [
        dialogButton('Agora não', onPressed: close, isOutline: true),
        dialogButton('Enviar para a conta', onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: close,
    );
  });
}

void showStartXLoginDialog(BuildContext context) => showDialog<void>(
    context: context, builder: (_) => const _StartXLoginDialog());

class _StartXLoginDialog extends StatefulWidget {
  const _StartXLoginDialog();

  @override
  State<_StartXLoginDialog> createState() => _StartXLoginDialogState();
}

class _StartXLoginDialogState extends State<_StartXLoginDialog> {
  final _name = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _obscurePassword = true;
  String? _formError;

  @override
  void dispose() {
    _name.dispose();
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final model = gFFI.carteiraModel;
    if (model.syncing.value) return;
    if (_login.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _formError = 'Informe e-mail e senha.');
      return;
    }
    if (_creating) {
      final problem = _name.text.trim().isEmpty
          ? 'Informe o seu nome.'
          : _password.text.length < 8
              ? 'Use uma senha de pelo menos 8 caracteres.'
              : null;
      setState(() => _formError = problem);
      if (problem != null) return;
      await model.signUp(_name.text, _login.text, _password.text);
    } else {
      setState(() => _formError = null);
      await model.signIn(_login.text, _password.text);
    }
    if (mounted && model.account.value != null) {
      Navigator.of(context).pop();
      if (model.localOnlyCount > 0 || model.hasLocalSectionsToMerge) _askMergeLocal();
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = gFFI.carteiraModel;
    return Obx(() => AlertDialog(
          title: Text(_creating ? 'Criar conta' : 'Entrar na conta'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                if (_creating)
                  TextField(
                    controller: _name,
                    autofocus: true,
                    enabled: !model.syncing.value,
                    decoration: const InputDecoration(labelText: 'Nome'),
                  ),
                TextField(
                  controller: _login,
                  autofocus: !_creating,
                  enabled: !model.syncing.value,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                ),
                TextField(
                  controller: _password,
                  obscureText: _obscurePassword,
                  enabled: !model.syncing.value,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Senha',
                    helperText: _creating ? 'Pelo menos 8 caracteres' : null,
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword ? 'Mostrar senha' : 'Ocultar senha',
                      icon: Icon(_obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
                if (_formError ?? model.syncError.value case final error?)
                  Text(error,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13)),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: model.syncing.value
                        ? null
                        : () => setState(() {
                              _creating = !_creating;
                              _formError = null;
                              model.syncError.value = null;
                            }),
                    child: Text(_creating
                        ? 'Já tenho conta. Entrar'
                        : 'Não tem conta? Criar conta'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: model.syncing.value ? null : () => Navigator.of(context).pop(),
              child: Text(translate('Cancel')),
            ),
            FilledButton(
              onPressed: model.syncing.value ? null : _submit,
              child: model.syncing.value
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_creating ? 'Criar conta' : 'Entrar'),
            ),
          ],
        ));
  }
}
