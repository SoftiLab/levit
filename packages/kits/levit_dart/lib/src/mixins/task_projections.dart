part of '../kit_library.dart';

// Only user-facing reads subscribe. A different controller may be the first
// reader, so allocate every reactive in the owning controller's boundary.
final class _TaskProjections {
  _TaskProjections(this._owner, this._history);

  final LevitTasksMixin _owner;
  final _TaskHistory _history;

  T _own<T extends LxReactive>(T Function() create) =>
      Lx.untracked(() => _owner.own(LxSpi.createOwned(create)));

  void _checkOpen() {
    if (_owner.isClosed) {
      throw StateError(
          'Reactive task state accessed after the controller was closed.');
    }
  }

  LxMap<String, LevitTaskDetails> get tasks {
    final existing = _history._observed;
    if (existing != null) return existing;
    _checkOpen();
    return _own(_history.observe);
  }

  late final _totalProgress = _own(
    () =>
        LxComputed<double>(() => _owner.progressWhere(), name: 'totalProgress'),
  );
  late final _isBusy = _own(
    () => LxComputed<bool>(() => _owner.isBusyWhere(), name: 'isBusy'),
  );
  late final _hasBlockingTasks = _own(
    () => LxComputed<bool>(
      () => _owner.isBusyWhere(blocksUserInteraction: true),
      name: 'hasBlockingTasks',
    ),
  );

  LxComputed<double> get totalProgress {
    _checkOpen();
    return _totalProgress;
  }

  LxComputed<bool> get isBusy {
    _checkOpen();
    return _isBusy;
  }

  LxComputed<bool> get hasBlockingTasks {
    _checkOpen();
    return _hasBlockingTasks;
  }

  Map<String, LevitTaskDetails> get _readableTasks =>
      _owner.isClosed ? _history._store : tasks;

  /// Returns the latest details for logical [id].
  LevitTaskDetails? taskDetails(String id) => _readableTasks[id];

  /// Returns the latest status for [id], or an idle status when absent.
  LxStatus<T> taskStatus<T>(String id) {
    final status = _readableTasks[id]?.status;
    if (status == null) return LxIdle<T>();
    final lastValue = status.lastValue as T?;
    return switch (status) {
      LxIdle() =>
        status.hasLastValue ? LxIdle<T>.retained(lastValue as T) : LxIdle<T>(),
      LxWaiting() => status.hasLastValue
          ? LxWaiting<T>.retained(lastValue as T)
          : LxWaiting<T>(),
      LxSuccess(:final value) => LxSuccess<T>(value as T),
      LxError(:final error, :final stackTrace) => status.hasLastValue
          ? LxError<T>.retained(error, lastValue as T, stackTrace)
          : LxError<T>(error, stackTrace),
    };
  }

  /// Whether logical [id] is queued, running, or waiting to retry.
  bool isTaskRunning(String id) {
    final phase = _readableTasks[id]?.phase;
    return _history.hasOverlap(id) ||
        phase == LevitTaskPhase.queued ||
        phase == LevitTaskPhase.running ||
        phase == LevitTaskPhase.retryWaiting;
  }

  /// Latest progress for logical [id].
  double taskProgress(String id) => _readableTasks[id]?.progress ?? 0;

  /// Whether matching tasks contain any queued, running, or retry-waiting work.
  bool isBusyWhere({String? category, bool? blocksUserInteraction}) {
    return _trackedExecutions.any((details) {
      if (!_matchesTaskFilter(
        details,
        category: category,
        blocksUserInteraction: blocksUserInteraction,
      )) {
        return false;
      }
      return details.phase != LevitTaskPhase.completed;
    });
  }

  Iterable<LevitTaskDetails> get _trackedExecutions =>
      _history.includingOverlaps(_readableTasks.values);

  /// Weighted progress across tasks matching category/blocking filters.
  double progressWhere({String? category, bool? blocksUserInteraction}) {
    var progress = 0.0;
    var weight = 0.0;
    for (final details in _trackedExecutions) {
      if (!_matchesTaskFilter(
        details,
        category: category,
        blocksUserInteraction: blocksUserInteraction,
      )) {
        continue;
      }
      final value = switch (details.status) {
        LxSuccess() => 1.0,
        LxWaiting() => details.progress,
        _ => 0.0,
      };
      progress += value * details.weight;
      weight += details.weight;
    }
    return weight == 0 ? 0 : progress / weight;
  }

  bool _matchesTaskFilter(
    LevitTaskDetails details, {
    String? category,
    bool? blocksUserInteraction,
  }) {
    if (category != null && details.metadata.category != category) return false;
    if (blocksUserInteraction != null &&
        details.metadata.blocksUserInteraction != blocksUserInteraction) {
      return false;
    }
    return true;
  }
}
