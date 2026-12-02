part of 'monitor_library.dart';

/// Session-local task transitions in sequence order, independent of the timeline.
///
/// The shared history and the optional selected execution each retain at most
/// [capacity] transitions. Replayed sequences occupy a single slot.
/// {@category SPI}
final class LevitTaskHistory {
  /// Maximum retained transitions in each buffer. Zero disables recording.
  final int capacity;
  final _recent = SplayTreeMap<int, LevitEventEnvelope>();
  final _selected = SplayTreeMap<int, LevitEventEnvelope>();
  String? _execution;

  LevitTaskHistory._(this.capacity);

  /// Retained transitions, including the inspector's selected execution.
  List<LevitEventEnvelope> get events {
    if (_selected.isEmpty) return List.unmodifiable(_recent.values);
    return List.unmodifiable(
        (SplayTreeMap.of(_recent)..addAll(_selected)).values);
  }

  /// Keeps the selected execution inspectable when other tasks fill the buffer.
  /// Pass null when leaving its details.
  void select(String? executionId) {
    if (_execution == executionId) return;
    _execution = executionId;
    _selected.clear();
    if (executionId == null) return;
    for (final e in _recent.values) {
      if (e.data['attributes']['executionId'] == executionId) {
        _selected[e.seq] = e;
      }
    }
  }

  /// Incorporates a live or replayed transition without changing the timeline.
  void retain(LevitEventEnvelope event) {
    if (capacity == 0 || !_isTaskTransition(event)) return;
    final attributes = event.data['attributes'];
    if (attributes is! Map || attributes['executionId'] is! String) return;
    if (event.data['seq'] is! int) return;
    void insert(SplayTreeMap<int, LevitEventEnvelope> target) {
      target[event.seq] = event;
      if (target.length > capacity) target.remove(target.firstKey());
    }

    insert(_recent);
    if (_execution == attributes['executionId']) insert(_selected);
  }
}
