part of '../kit_library.dart';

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
  String? groupId,
}) async {
  if (cachePolicy == null) return;

  final cacheKey = _resolveTaskCacheKey(taskId, cachePolicy, groupId: groupId);
  try {
    await cacheProvider.write(cacheKey, {
      'expiresAt': DateTime.now().add(cachePolicy.ttl).millisecondsSinceEpoch,
      'data': cachePolicy.toJson(result),
    });
  } catch (_) {
    // Cache backend write failures should not re-run succeeded task work.
  }
}
