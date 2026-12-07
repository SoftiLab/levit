import 'package:vm_service/vm_service.dart' as vm;

/// Matches stored field references without evaluating getters or initializers.
/// VM object IDs can expire and are not stable across requests. Hashes are
/// hints for labels only. Skip ambiguous, unsupported and missing references.
Future<Map<int, String>> inferFieldNames(
  Object? hints,
  Future<vm.Obj> Function(String) inspect,
) async {
  final names = <int, String>{};
  if (hints is! Map) return names;
  final elapsed = Stopwatch()..start();
  const budget = Duration(milliseconds: 500);
  final seen = <int>{};
  for (final entry in hints.entries.take(64)) {
    final remaining = budget - elapsed.elapsed;
    if (remaining <= Duration.zero) break;
    final targets = entry.value;
    if (entry.key is! String || targets is! Map) continue;
    try {
      final owner = await inspect(entry.key as String).timeout(remaining);
      if (owner is! vm.Instance || owner.classRef?.name == null) continue;
      for (final field in owner.fields ?? <vm.BoundField>[]) {
        final ref = field.value;
        final name = field.name ?? field.decl?.name;
        if (ref is! vm.InstanceRef || name is! String) continue;
        final hash = ref.identityHashCode;
        if (hash == null) continue;
        final id = targets[hash.toString()];
        if (id is! int || id < 0) continue;
        if (!seen.add(id)) {
          names.remove(id);
        } else {
          names[id] = '${owner.classRef!.name}.$name';
        }
      }
    } catch (_) {
      // Expired references or a disconnected debugger leave stable fallbacks.
    }
  }
  return names;
}
