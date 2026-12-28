part of '../kit_library.dart';

/// Interface for task result caching.
///
/// Ships with [LevitTaskCacheProvider.inMemory] for in-memory caching. Custom
/// or persistent storage adapters can implement this interface.
///
/// {@category Tasks & Concurrency}
abstract class LevitTaskCacheProvider {
  /// Base constructor.
  const LevitTaskCacheProvider();

  /// Writes [data] to the cache under [key].
  Future<void> write(String key, Map<String, dynamic> data);

  /// Reads cached data for [key]. Returns `null` if not found.
  Future<Map<String, dynamic>?> read(String key);

  /// Deletes cached data for [key].
  Future<void> delete(String key);

  /// Creates a default in-memory [LevitTaskCacheProvider] with LRU eviction.
  ///
  /// [maxEntries] defaults to `512` and must be at least `1` (throws a
  /// [RangeError] otherwise). Nested `Map` and `List` values are deep-cloned
  /// on both [write] and [read] so caller mutations cannot corrupt cached
  /// entries.
  factory LevitTaskCacheProvider.inMemory({int maxEntries}) =
      _InMemoryTaskCacheProvider;
}

/// A default in-memory implementation of [LevitTaskCacheProvider].
class _InMemoryTaskCacheProvider implements LevitTaskCacheProvider {
  _InMemoryTaskCacheProvider({this.maxEntries = 512}) {
    if (maxEntries < 1) {
      throw RangeError.value(maxEntries, 'maxEntries', 'Must be at least 1.');
    }
  }

  final int maxEntries;
  final Map<String, Map<String, dynamic>> _cache = {};

  static dynamic _cloneValue(dynamic value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _cloneValue(entry.value),
      };
    }
    if (value is List) {
      return [for (final item in value) _cloneValue(item)];
    }
    return value;
  }

  @override
  Future<void> write(String key, Map<String, dynamic> data) async {
    _cache.remove(key);
    while (_cache.length >= maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = _cloneValue(data) as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    final stored = _cache.remove(key);
    if (stored == null) return null;
    _cache[key] = stored;
    return _cloneValue(stored) as Map<String, dynamic>;
  }

  @override
  Future<void> delete(String key) async {
    _cache.remove(key);
  }
}

/// Configuration for caching a task's result.
///
/// Reads bypass the cache during writes to the same provider object and key.
/// Within one isolate, the last writer to finish reconciles the newest
/// payload or removes a cancelled result. Writes remain best effort.
///
/// {@category Tasks & Concurrency}
class LevitTaskCachePolicy<T> {
  /// Unique key for the cached result.
  ///
  /// When `null`, root-group tasks use the logical task ID directly, while
  /// tasks in a child [LevitTaskGroup] scope the key as
  /// `'${group.id}::$taskId'`.
  final String? key;

  /// Time-to-live for the cached result.
  final Duration ttl;

  /// Function to serialize the task result to JSON.
  final Map<String, dynamic> Function(T value) toJson;

  /// Function to deserialize the task result from JSON.
  final T Function(Map<String, dynamic> json) fromJson;

  /// Creates a caching policy.
  const LevitTaskCachePolicy({
    this.key,
    required this.ttl,
    required this.toJson,
    required this.fromJson,
  });
}

// Providers need not finish asynchronous writes in invocation order. Retain
// the newest payload only while writes overlap, shared across engines using
// the same provider. A late writer repairs its own stale commit before exit.
final _cacheWrites = Expando<Map<String, _PendingCacheWrite>>();

class _PendingCacheWrite {
  int writers = 0;
  late Map<String, dynamic> latest;
  late _LevitTaskCancellation cancellation;
}

class _TaskCacheHit<T> {
  final T result;

  const _TaskCacheHit(this.result);
}

String _resolveTaskCacheKey(
  String taskId,
  dynamic cachePolicy, {
  String? groupId,
}) {
  final explicitKey = cachePolicy.key as String?;
  if (explicitKey != null) return explicitKey;
  if (groupId != null) return '$groupId::$taskId';
  return taskId;
}

Future<_TaskCacheHit<T>?> _readCachedTaskResult<T>({
  required LevitTaskCacheProvider cacheProvider,
  required String taskId,
  required dynamic cachePolicy,
  String? groupId,
}) async {
  if (cachePolicy == null) return null;

  final cacheKey = _resolveTaskCacheKey(taskId, cachePolicy, groupId: groupId);
  // Never serve a partially committed or superseded payload.
  if (_cacheWrites[cacheProvider]?.containsKey(cacheKey) ?? false) return null;
  final cachedJson = await cacheProvider.read(cacheKey);
  if (cachedJson == null) return null;

  try {
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      cachedJson['expiresAt'] as int,
    );
    if (DateTime.now().isAfter(expiresAt)) {
      try {
        await cacheProvider.delete(cacheKey);
      } catch (_) {}
      return null;
    }

    final data = cachedJson['data'] as Map<String, dynamic>;
    return _TaskCacheHit(cachePolicy.fromJson(data) as T);
  } catch (_) {
    try {
      await cacheProvider.delete(cacheKey);
    } catch (_) {}
    return null;
  }
}

Future<void> _writeCachedTaskResult<T>({
  required LevitTaskCacheProvider cacheProvider,
  required String taskId,
  required dynamic cachePolicy,
  required T result,
  required _LevitTaskCancellation cancellation,
  String? groupId,
}) async {
  if (cachePolicy == null) return;

  final cacheKey = _resolveTaskCacheKey(taskId, cachePolicy, groupId: groupId);
  try {
    final payload = <String, dynamic>{
      'expiresAt': DateTime.now().add(cachePolicy.ttl).millisecondsSinceEpoch,
      'data': cachePolicy.toJson(result),
    };
    final writes = _cacheWrites[cacheProvider] ??= {};
    final pending = writes.putIfAbsent(cacheKey, _PendingCacheWrite.new);
    pending.writers++;
    pending.latest = payload;
    pending.cancellation = cancellation;
    try {
      while (true) {
        final writing = pending.latest;
        final cancelled = pending.cancellation.isCancelled;
        if (cancelled) {
          // With a single worker the replacement cannot start until this
          // write settles. It must not find the superseded result on disk.
          await cacheProvider.delete(cacheKey);
        } else {
          await cacheProvider.write(cacheKey, writing);
        }
        // Only the last writer needs to repair an out-of-order commit.
        if (pending.writers > 1 ||
            (identical(writing, pending.latest) &&
                cancelled == pending.cancellation.isCancelled)) {
          break;
        }
      }
    } finally {
      if (--pending.writers == 0) writes.remove(cacheKey);
    }
  } catch (_) {
    // Cache backend write failures should not re-run succeeded task work.
  }
}
