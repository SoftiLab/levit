part of '../kit_library.dart';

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
