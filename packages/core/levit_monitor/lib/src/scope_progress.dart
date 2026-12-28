part of 'monitor_library.dart';

// A checked view of a frozen v1 list. Keep the record compact until a reader
// asks for the expanded map, even when a scope changes many times per batch.
extension type _ScopeProgressV1._(List _record) {
  static const version = 1;
  static const _closing = 1, _disposed = 2;
  static const _factory = 1,
      _async = 2,
      _lazy = 4,
      _permanent = 8,
      _instantiated = 16,
      _retiring = 32;

  int get id => _record[0] as int;
  String get name => _record[1] as String;
  int? get parentId {
    final ancestry = _record[4] as List;
    return ancestry.isEmpty ? null : ancestry.first[0] as int;
  }

  // Filtering retained events only needs the id. Unknown versions do not
  // match and must not interrupt a timeline query.
  static bool matchesScope(Map<String, dynamic> data, int id) {
    final raw = data['scope'];
    return data['version'] == version &&
        raw is List &&
        raw.isNotEmpty &&
        raw.first == id;
  }

  static List<Object?> encode(LevitScopeDescription description) => [
        description.id,
        description.name,
        (description.isClosing ? _closing : 0) |
            (description.isDisposed ? _disposed : 0),
        description.pendingInitializations,
        [
          for (final parent in description.ancestry) [parent.id, parent.name],
        ],
        [
          for (final child in description.ownedChildren) [child.id, child.name],
        ],
        [
          for (final entry in description.registrations)
            [
              entry.key,
              entry.type,
              entry.aliasOf,
              (entry.isFactory ? _factory : 0) |
                  (entry.isAsync ? _async : 0) |
                  (entry.isLazy ? _lazy : 0) |
                  (entry.permanent ? _permanent : 0) |
                  (entry.isInstantiated ? _instantiated : 0) |
                  (entry.isClosing ? _retiring : 0),
              entry.pendingInitializations,
              entry.ownedInstances,
            ],
        ],
      ];

  factory _ScopeProgressV1.read(Map<String, dynamic> data) {
    if (data['version'] != version) {
      throw FormatException(
        'Unsupported scope progress version: ${data['version']}',
      );
    }
    final raw = data['scope'];
    if (raw is! List || raw.length < 7) {
      throw const FormatException('Invalid scope progress record.');
    }
    final id = raw[0];
    final name = raw[1];
    final flags = raw[2];
    final pending = raw[3];
    final ancestry = raw[4];
    final ownedChildren = raw[5];
    final registrations = raw[6];
    if (id is! int ||
        name is! String ||
        flags is! int ||
        pending is! int ||
        ancestry is! List ||
        ownedChildren is! List ||
        registrations is! List) {
      throw const FormatException('Invalid scope progress field types.');
    }
    _checkIdentities(ancestry, 'ancestry');
    _checkIdentities(ownedChildren, 'child');
    for (final entry in registrations) {
      if (entry is! List ||
          entry.length < 6 ||
          entry[0] is! String ||
          entry[1] is! String ||
          (entry[2] != null && entry[2] is! String) ||
          entry[3] is! int ||
          entry[4] is! int ||
          entry[5] is! int) {
        throw const FormatException(
          'Invalid scope progress registration entry.',
        );
      }
    }
    return _ScopeProgressV1._(raw);
  }

  static void _checkIdentities(List identities, String kind) {
    for (final pair in identities) {
      if (pair is! List ||
          pair.length < 2 ||
          pair[0] is! int ||
          pair[1] is! String) {
        throw FormatException('Invalid scope progress $kind entry.');
      }
    }
  }

  static List<Map<String, dynamic>> _identities(List pairs) => [
        for (final pair in pairs) {'id': pair[0], 'name': pair[1]},
      ];

  Map<String, dynamic> expand() {
    final flags = _record[2] as int;
    final parsedRegistrations = <Map<String, dynamic>>[];
    for (final entry in _record[6] as List) {
      final entryFlags = entry[3] as int;
      parsedRegistrations.add({
        'key': entry[0] as String,
        'type': entry[1] as String,
        'aliasOf': entry[2] as String?,
        'isFactory': entryFlags & _factory != 0,
        'isAsync': entryFlags & _async != 0,
        'isLazy': entryFlags & _lazy != 0,
        'permanent': entryFlags & _permanent != 0,
        'isInstantiated': entryFlags & _instantiated != 0,
        'isClosing': entryFlags & _retiring != 0,
        'pendingInitializations': entry[4] as int,
        'ownedInstances': entry[5] as int,
      });
    }
    return {
      'id': id,
      'name': name,
      'isClosing': flags & _closing != 0,
      'isDisposed': flags & _disposed != 0,
      'pendingInitializations': _record[3],
      'parentScopeId': parentId,
      'ancestry': _identities(_record[4] as List),
      'ownedChildren': _identities(_record[5] as List),
      'registrations': parsedRegistrations,
    };
  }
}
