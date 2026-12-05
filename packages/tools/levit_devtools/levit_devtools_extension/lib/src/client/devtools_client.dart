import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

/// Response from `ext.levit.getSnapshot`.
final class LevitRemoteSnapshotResult {
  /// Whether `LevitDevTools` / `LevitMonitor` is attached in the target isolate.
  final bool attached;

  /// Raw redacted snapshot map matching [LevitStateSnapshot.toJson], if attached.
  final Map<String, dynamic>? snapshot;

  /// Best-effort, display-only labels for this snapshot.
  final Map<int, String> inferredNames;

  /// Recent redacted error summaries captured by the target transport.
  final List<Map<String, dynamic>> recentErrors;

  /// Total dropped events reported by the target runtime.
  final int droppedEvents;

  const LevitRemoteSnapshotResult({
    required this.attached,
    this.snapshot,
    this.inferredNames = const {},
    this.recentErrors = const [],
    this.droppedEvents = 0,
  });

  /// Represents an isolate where `levit_devtools` is not attached.
  const LevitRemoteSnapshotResult.unattached()
      : attached = false,
        snapshot = null,
        inferredNames = const {},
        recentErrors = const [],
        droppedEvents = 0;
}

/// Read-only transport abstraction between the DevTools UI and the target app.
///
/// Implements [LevitDisposable] so any [LScope] that constructs a client owns
/// and awaits its cleanup automatically on scope teardown.
abstract interface class LevitDevToolsClient implements LevitDisposable {
  /// Fetches the current redacted runtime snapshot and recent error summaries.
  Future<LevitRemoteSnapshotResult> fetchSnapshot();

  /// Fetches retained history envelopes from the target isolate.
  Future<List<LevitEventEnvelope>> fetchHistory({int limit = 500});

  /// Live stream of redacted [LevitEventEnvelope]s from `ext.levit.event`.
  Stream<LevitEventEnvelope> get events;

  /// Emits `true` when the target VM Service connection/isolate becomes ready.
  Stream<bool> get connectionChanges;

  /// Releases subscriptions owned by this client.
  @override
  Future<void> dispose();
}
