import 'dart:convert';
import 'package:levit_monitor/spi.dart';

/// A location in the collection's bounded monitor preview.
final class CollectionItem {
  const CollectionItem(this.sourceId, this.parentKind, this.value);
  final String sourceId;
  final String parentKind;
  final Object? value;
  String get previewType => switch (value) {
        Map() => 'map',
        List() => 'list',
        String() => 'string',
        bool() => 'bool',
        num() => 'number',
        _ => 'null',
      };
}

/// One session-local object in the ownership tree.
final class ExplorerObject {
  final String id, name, kind;
  final String? parent;
  final LevitScopeModel? scope;
  final LevitReactiveModel? reactive;
  final LevitDependencyModel? registration;
  final Map? metadata;
  final CollectionItem? item;

  const ExplorerObject(this.id, this.name, this.kind,
      {this.parent,
      this.scope,
      this.reactive,
      this.registration,
      this.metadata,
      this.item});

  String get family => reactive?.reactiveKind ?? item?.previewType ?? kind;

  String? get collectionKind {
    final r = reactive;
    if (r != null &&
        (r.isSensitive ||
            const {'worker', 'asyncComputed', 'future', 'stream'}
                .contains(r.reactiveKind))) {
      return null;
    }
    return switch (item?.value ?? r?.structuredValue?['value']) {
      Map() => 'map',
      List() => r?.reactiveKind == 'set' ? 'set' : 'list',
      _ => null,
    };
  }
}

enum ExplorerFilter {
  all('All objects'),
  sensitive('Sensitive reactives'),
  unowned('Unowned reactives'),
  computed('Computed reactives'),
  highListeners('High listeners'),
  closing('Closing scopes'),
  pending('Pending initializations');

  final String label;
  const ExplorerFilter(this.label);
}

/// Joins progress-only registrations and live ownership using IDs rather than labels.
final class ExplorerModel {
  final objects = <String, ExplorerObject>{};
  final progressDetails = <String, List<Map>>{};
  final _progressIds = <(int, String), String>{};
  String? aliasTarget(ExplorerObject node) {
    final alias = node.metadata?['aliasOf'];
    if (alias is! String || node.parent == null) return null;
    final scope = objects[node.parent]?.scope;
    return scope == null
        ? null
        : _progressIds[(scope.id, alias)] ?? 'registration:${scope.id}:$alias';
  }

  final children = <String?, List<ExplorerObject>>{};

  ExplorerModel(LevitStateSnapshot snapshot) {
    final taggedTypes = <(int, String)>{};
    for (final d in snapshot.dependencies.values) {
      for (var i = d.key.indexOf('_', 1);
          i >= 0;
          i = d.key.indexOf('_', i + 1)) {
        taggedTypes.add((d.scopeId, d.key.substring(0, i)));
      }
    }
    for (final s in snapshot.scopes.values) {
      final id = 'scope:${s.id}';
      objects[id] = ExplorerObject(id, s.name, 'scope',
          scope: s,
          parent: snapshot.scopes.containsKey(s.parentScopeId)
              ? 'scope:${s.parentScopeId}'
              : null);
      for (final r in (s.progress['registrations'] as List? ?? const [])
          .whereType<Map>()) {
        final key = r['key'] as String;
        final type = r['type'];
        final isDefault = type is String && key == '$type#default';
        final canonicalKey = isDefault ? type : key;
        final rid = 'registration:${s.id}:$canonicalKey';
        // Scope descriptions intentionally hide raw tags. Never attribute an
        // opaque record to a live tagged instance by its type or list order.
        if (r['aliasOf'] == null &&
            type is String &&
            key.startsWith('$type#tag') &&
            taggedTypes.contains((s.id, type))) {
          (progressDetails[id] ??= []).add(r);
          continue;
        }
        _progressIds[(s.id, key)] = rid;
        objects[rid] = ExplorerObject(rid, canonicalKey, 'service',
            parent: id, metadata: r);
      }
    }
    for (final entry in snapshot.dependencies.entries) {
      final r = entry.value;
      final id = 'registration:${entry.key}';
      objects[id] = ExplorerObject(
          id, r.key, r.type.name == 'other' ? 'service' : r.type.name,
          parent: 'scope:${r.scopeId}',
          registration: r,
          metadata: objects[id]?.metadata);
    }
    for (final r in snapshot.variables.values) {
      final id = 'reactive:${r.id}';
      final owner = r.ownerNodeId;
      if (r.ownerView case final view?) {
        objects[owner] = ExplorerObject(owner, view.label, 'view',
            parent: 'scope:${r.scopeId}');
      }
      final node = ExplorerObject(id, r.displayName, 'reactive',
          reactive: r,
          parent: objects.containsKey(owner) ? owner : 'scope:${r.scopeId}');
      objects[id] = node;
      if (node.collectionKind case final kind?) {
        _addItems(node.id, kind, id, r.structuredValue?['value']);
      }
      for (final view in r.views.entries) {
        final vid = 'view:${view.key}';
        objects[vid] = ExplorerObject(vid, view.value, 'view');
      }
    }
    for (final node in objects.values) {
      final parent = objects.containsKey(node.parent) ? node.parent : null;
      (children[parent] ??= []).add(node);
    }
    for (final siblings in children.values) {
      // Map insertion order, set iteration order and numeric list order come
      // from the captured collection.
      if (siblings.first.item != null) continue;
      siblings.sort((a, b) {
        if ((a.kind == 'scope') != (b.kind == 'scope')) {
          return a.kind == 'scope' ? -1 : 1;
        }
        final name = a.name.compareTo(b.name);
        return name != 0 ? name : a.id.compareTo(b.id);
      });
    }
  }

  void _addItems(
      String parentId, String kind, String sourceId, Object? preview) {
    // Escape path separators without re-encoding potentially truncated Unicode.
    String segmentOf(String text) =>
        text.replaceAll('~', '~0').replaceAll('/', '~1');

    void add(String segment, String label, Object? value) {
      final id = '$parentId/$segment';
      final node = ExplorerObject(id, label, 'item',
          parent: parentId, item: CollectionItem(sourceId, kind, value));
      objects[id] = node;
      if (node.collectionKind case final nestedKind?) {
        _addItems(id, nestedKind, sourceId, value);
      }
    }

    if (preview is Map) {
      for (final entry in preview.entries) {
        final key = entry.key as String;
        add('key:${segmentOf(key)}', key.isEmpty ? '""' : key, entry.value);
      }
    } else if (preview is List) {
      if (kind == 'set') {
        // Different application objects can produce the same display preview.
        final occurrences = <String, int>{};
        for (final value in preview) {
          final member = jsonEncode(value);
          final occurrence =
              occurrences.update(member, (n) => n + 1, ifAbsent: () => 0);
          add('member:${segmentOf(member)}:$occurrence', member, value);
        }
      } else {
        for (var i = 0; i < preview.length; i++) {
          add('index:$i', '[$i]', preview[i]);
        }
      }
    }
  }

  List<ExplorerObject> path(ExplorerObject node) {
    final trail = <ExplorerObject>[];
    final seen = <String>{};
    ExplorerObject? current = node;
    while (current != null && seen.add(current.id)) {
      trail.add(current);
      current = objects[current.parent];
    }
    return trail.reversed.toList();
  }

  bool matches(ExplorerObject n, ExplorerFilter filter, int threshold) {
    final r = n.reactive;
    return switch (filter) {
      ExplorerFilter.all => true,
      ExplorerFilter.sensitive => r?.isSensitive == true,
      ExplorerFilter.unowned =>
        r != null && (r.ownerId == null || r.ownerId == '?' || r.ownerId == ''),
      ExplorerFilter.computed => r != null &&
          (r.reactiveKind == 'computed' ||
              r.reactiveKind == 'asyncComputed' ||
              r.dependencies.isNotEmpty),
      ExplorerFilter.highListeners => r != null && r.listenerCount >= threshold,
      ExplorerFilter.closing => n.scope?.progress['isClosing'] == true,
      ExplorerFilter.pending => (n.scope?.pendingInitializations ?? 0) > 0 ||
          (n.metadata?['pendingInitializations'] as int? ?? 0) > 0,
    };
  }

  Iterable<(ExplorerObject, int)> rows(String query, ExplorerFilter filter,
      int threshold, Set<String> collapsed) sync* {
    final q = query.trim().toLowerCase();
    final searching = q.isNotEmpty || filter != ExplorerFilter.all;
    final visible = <String>{};
    if (searching) {
      for (final n in objects.values) {
        final r = n.reactive;
        final scalar = n.collectionKind == null ? n.item?.value : null;
        if (matches(n, filter, threshold) &&
            '${n.name} ${n.kind} ${n.family} ${n.id} #${n.id.split(':').last} ${r?.ownerId ?? ''} ${r?.valueType ?? ''} ${scalar ?? ''}'
                .toLowerCase()
                .contains(q)) {
          visible.addAll(path(n).map((p) => p.id));
          if (n.collectionKind != null) visible.addAll(familyOf(n, true));
        }
      }
    }
    final stack = [
      for (final root in (children[null] ?? const <ExplorerObject>[]).reversed)
        (root, 0)
    ];
    final visited = <String>{};
    while (stack.isNotEmpty) {
      final (n, depth) = stack.removeLast();
      if (!visited.add(n.id) || (searching && !visible.contains(n.id))) {
        continue;
      }
      if (n.kind == 'view' && !searching && !children.containsKey(n.id)) {
        continue;
      }
      yield (n, depth);
      if (searching || !collapsed.contains(n.id)) {
        for (final child
            in (children[n.id] ?? const <ExplorerObject>[]).reversed) {
          stack.add((child, depth + 1));
        }
      }
    }
  }

  Set<String> familyOf(ExplorerObject node, bool descendants) {
    final ids = <String>{node.id};
    final pending = [node.id];
    while (descendants && pending.isNotEmpty) {
      for (final child
          in children[pending.removeLast()] ?? const <ExplorerObject>[]) {
        if (ids.add(child.id)) pending.add(child.id);
      }
    }
    return ids;
  }

  static bool related(LevitEventEnvelope event, Set<String> ids,
      {required bool includeChildren}) {
    bool matches(Map d) {
      final attrs = d['attributes'];
      final context = d['context'];
      if (d['type'] == 'scope_progress' && d['version'] == 1) {
        final scope = d['scope'];
        return scope is List &&
            scope.isNotEmpty &&
            ids.contains('scope:${scope.first}');
      }
      final owner = d['ownerId'];
      return (includeChildren &&
              owner is String &&
              ids.contains(LevitReactiveModel.nodeForOwnerPath(owner))) ||
          ids.contains('reactive:${d['reactiveId']}') ||
          ids.contains('registration:${d['scopeId']}:${d['key']}') ||
          (d['key'] == null &&
              d['reactiveId'] == null &&
              ids.contains('scope:${d['scopeId']}')) ||
          (context is Map &&
              context['data'] is Map &&
              context['data']['kind'] == 'view' &&
              ids.contains('view:${context['id']}')) ||
          (attrs is Map && ids.contains('registration:${attrs['ownerPath']}'));
    }

    final entries = event.data['entries'];
    return matches(event.data) ||
        (entries is List && entries.whereType<Map>().any(matches));
  }
}
