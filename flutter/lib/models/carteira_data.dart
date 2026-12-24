import 'dart:convert';

const carteiraGroupSeparator = ' / ';
const carteiraMaxGroupRunes = 120;

String cleanCarteiraSegment(String raw) => raw.replaceAll('/', '-').trim();

bool carteiraGroupContains(String group, String path) =>
    path == group ||
    (group.isNotEmpty && path.startsWith('$group$carteiraGroupSeparator'));

class CarteiraPeer {
  final String id;
  String alias;
  String groupName;

  CarteiraPeer(this.id, this.alias, this.groupName);

  Map<String, dynamic> toJson() => {'id': id, 'alias': alias, 'group': groupName};

  static CarteiraPeer? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final alias = json['alias'];
    final group = json['group'];
    return CarteiraPeer(
      id,
      alias is String ? alias : '',
      group is String ? group : '',
    );
  }
}

/// Pure data + rules for the "Carteira" (wallet) tab: peers grouped locally.
/// No Flutter/FFI imports so it can be unit-tested on the VM.
class CarteiraData {
  final List<CarteiraPeer> peers = [];

  /// Groups created on their own (a network or a branch with no device yet);
  /// the others exist only while a device is in them.
  final Set<String> createdGroups = {};
  final Map<String, Set<String>> networkSections = {};

  void saveNetworkSection(String name, Set<String> networks, {String? previous}) {
    if (name.isEmpty || (name != previous && networkSections.containsKey(name))) return;
    final roots = groups.map((path) => path.split(carteiraGroupSeparator).first).toSet();
    final selected = networks.intersection(roots);
    networkSections.remove(previous);
    for (final members in networkSections.values) {
      members.removeAll(selected);
    }
    networkSections[name] = selected;
    // An assigned network remains a folder even when its last device is moved.
    createdGroups.addAll(selected);
  }

  List<String> get groups {
    final names = {
      ...peers.map((p) => p.groupName).where((g) => g.isNotEmpty),
      ...createdGroups,
    }.toList();
    names.sort();
    return names;
  }

  String? sectionOf(String network) {
    for (final entry in networkSections.entries) {
      if (entry.value.contains(network)) return entry.key;
    }
    return null;
  }

  void _pruneSections() {
    final roots =
        groups.map((path) => path.split(carteiraGroupSeparator).first).toSet();
    for (final members in networkSections.values) {
      members.retainAll(roots);
    }
  }

  bool groupExists(String path) =>
      path.isNotEmpty && groups.any((g) => carteiraGroupContains(path, g));

  /// Validates that [newPath] and every rewritten descendant stay within the
  /// server's 120-rune limit.
  bool exceedsMaxGroupLength(String newPath, {String? oldPrefix}) {
    if (newPath.runes.length > carteiraMaxGroupRunes) return true;
    if (oldPrefix == null || oldPrefix.isEmpty) return false;
    for (final g in groups) {
      if (carteiraGroupContains(oldPrefix, g)) {
        final rewritten = newPath + g.substring(oldPrefix.length);
        if (rewritten.runes.length > carteiraMaxGroupRunes) return true;
      }
    }
    return false;
  }

  void addGroup(String path) {
    if (path.isNotEmpty) createdGroups.add(path);
  }

  /// Removes [path]. By default refuses when a device is inside; pass
  /// [deleteDevices] to remove those devices or [moveDevicesTo] to move them
  /// atomically in the same save.
  void removeGroup(String path,
      {bool deleteDevices = false, String? moveDevicesTo}) {
    final hasDevices =
        peers.any((p) => carteiraGroupContains(path, p.groupName));
    if (hasDevices) {
      if (deleteDevices) {
        peers.removeWhere((p) => carteiraGroupContains(path, p.groupName));
      } else if (moveDevicesTo != null) {
        for (final p in peers) {
          if (carteiraGroupContains(path, p.groupName)) {
            p.groupName = moveDevicesTo;
          }
        }
      } else {
        return;
      }
    }
    final isBranch = path.contains(carteiraGroupSeparator);
    final parent = isBranch ? path.split(carteiraGroupSeparator).first : '';
    createdGroups.removeWhere((g) => carteiraGroupContains(path, g));
    if (isBranch &&
        parent.isNotEmpty &&
        !groups.any((g) => carteiraGroupContains(parent, g))) {
      // Removing the last branch must not silently erase its parent network.
      createdGroups.add(parent);
    }
    for (final members in networkSections.values) {
      members.remove(path);
    }
    _pruneSections();
  }

  List<CarteiraPeer> peersInGroup(String group) =>
      peers.where((p) => p.groupName == group).toList();

  CarteiraPeer? peerById(String id) {
    for (final p in peers) {
      if (p.id == id) return p;
    }
    return null;
  }

  void addPeer(String id, String alias, String groupName) {
    final existing = peerById(id);
    if (existing != null) {
      existing.alias = alias;
      existing.groupName = groupName;
      return;
    }
    peers.add(CarteiraPeer(id, alias, groupName));
  }

  void removePeer(String id) {
    peers.removeWhere((p) => p.id == id);
  }

  void moveToGroup(String id, String groupName) {
    peerById(id)?.groupName = groupName;
  }

  /// Renaming a network carries its branches along.
  void renameGroup(String oldName, String newName) {
    String renamed(String path) => carteiraGroupContains(oldName, path)
        ? newName + path.substring(oldName.length)
        : path;
    for (final p in peers) {
      p.groupName = renamed(p.groupName);
    }
    final created = createdGroups.map(renamed).toSet();
    createdGroups
      ..clear()
      ..addAll(created);
    if (oldName == newName) return;
    final alreadyAssigned = networkSections.values.any((members) => members.contains(newName));
    for (final members in networkSections.values) {
      if (members.remove(oldName) && !alreadyAssigned) members.add(newName);
    }
    _pruneSections();
  }

  /// Edits a network's name and optionally assigns/clears its network section
  /// in a single atomic change.
  void editNetwork(String oldName, String newName,
      {String? section, bool updateSection = false}) {
    if (newName.isEmpty) return;
    if (oldName != newName) {
      renameGroup(oldName, newName);
    }
    if (updateSection) {
      for (final members in networkSections.values) {
        members.remove(newName);
      }
      if (section != null &&
          section.isNotEmpty &&
          networkSections.containsKey(section)) {
        networkSections[section]!.add(newName);
        createdGroups.add(newName);
      }
    }
    _pruneSections();
  }

  /// Renames a branch or moves it to another network (or promotes it to root).
  void editBranch(String oldPath, String newPath) {
    if (newPath.isEmpty || oldPath == newPath) return;
    final oldRoot = oldPath.split(carteiraGroupSeparator).first;
    final newRoot = newPath.split(carteiraGroupSeparator).first;
    final hadOldRoot = oldPath.contains(carteiraGroupSeparator);
    renameGroup(oldPath, newPath);
    if (hadOldRoot &&
        oldRoot != newRoot &&
        !groups.any((g) => carteiraGroupContains(oldRoot, g))) {
      // Moving the last branch out keeps the origin network folder intact.
      createdGroups.add(oldRoot);
    }
    _pruneSections();
  }

  Map<String, List<String>> get _sectionNames => {
        for (final entry in networkSections.entries) entry.key: entry.value.toList(),
      };

  String serialize() => jsonEncode({
        'peers': peers.map((peer) => peer.toJson()).toList(),
        'groups': createdGroups.toList(),
        if (networkSections.isNotEmpty) 'sections': _sectionNames,
      });

  // The existing server round-trips a list of unique strings of at most 120
  // characters. Reserve versioned records for layout, leaving every device's
  // network/branch path (which may itself be 120 characters) untouched.
  static const _sectionPrefix = '/secoes/v1/';
  static final _sectionRecord = RegExp(r'^/secoes/v1/(\d+)/(\d+)/([A-Za-z0-9_=-]+)$');
  List<String> get serverGroups {
    final result = createdGroups.toList();
    if (networkSections.isEmpty) return result;
    final layout = base64Url.encode(utf8.encode(jsonEncode(_sectionNames)));
    const size = 96;
    final count = (layout.length + size - 1) ~/ size;
    for (var index = 0; index < count; index++) {
      final end = ((index + 1) * size).clamp(0, layout.length);
      result.add('$_sectionPrefix$count/$index/${layout.substring(index * size, end)}');
    }
    return result;
  }

  static CarteiraData fromServer(List<dynamic> devices, List<dynamic> groups) {
    final folders = groups.whereType<String>().toList();
    final records = folders.map(_sectionRecord.firstMatch).whereType<RegExpMatch>().toList();
    final parts = <int, String>{};
    for (final record in records) {
      if (int.tryParse(record[1]!) != records.length) break;
      final index = int.tryParse(record[2]!);
      if (index == null || index < 0 || index >= records.length) break;
      parts[index] = record[3]!;
    }
    if (parts.isNotEmpty && parts.length == records.length) {
      try {
        final encoded = List.generate(parts.length, (i) => parts[i]!).join();
        final layout = jsonDecode(utf8.decode(base64Url.decode(encoded)));
        if (layout is Map<String, dynamic> &&
            layout.values.every((v) => v is List && v.every((n) => n is String))) {
          return _fromMap({
            'peers': devices,
            'groups': folders.where((g) => !_sectionRecord.hasMatch(g)).toList(),
            'sections': layout,
          });
        }
      } on FormatException {
        // An unrelated legacy folder sharing the prefix remains visible.
      }
    }
    return _fromMap({'peers': devices, 'groups': folders});
  }

  static CarteiraData deserialize(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) return _fromMap(decoded);
    } on FormatException {
      // Invalid JSON opens an empty wallet.
    }
    return CarteiraData();
  }

  static CarteiraData _fromMap(Map decoded) {
    final data = CarteiraData();
    final groups = decoded['groups'];
    if (groups is List) groups.whereType<String>().forEach(data.addGroup);
    final list = decoded['peers'];
    if (list is List) {
      for (final entry in list) {
        final peer = CarteiraPeer.fromJson(entry);
        if (peer != null) data.peers.add(peer);
      }
    }
    final sections = decoded['sections'];
    if (sections is Map<String, dynamic>) {
      final roots = data.groups.map((path) => path.split(carteiraGroupSeparator).first).toSet();
      for (final entry in sections.entries) {
        final members = entry.value;
        if (entry.key.isNotEmpty && members is List) {
          data.networkSections[entry.key] = members.whereType<String>().where(roots.remove).toSet();
        }
      }
    }
    return data;
  }
}
