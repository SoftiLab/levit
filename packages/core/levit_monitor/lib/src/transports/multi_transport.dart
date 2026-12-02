part of '../monitor_library.dart';

/// A transport that broadcasts each frozen event to multiple underlying
/// [transports].
///
/// Calls `event.freeze()` once before fan-out, executes [send], [flush], and
/// [close] sequentially across all transports on a best-effort basis (throwing
/// an aggregated [LevitMonitorException] if any fail), sums [droppedEvents],
/// and merges [onConnect] signals.
///
/// ```dart
/// await LevitMonitor.attach(
///   transport: LevitMultiTransport([
///     LevitConsoleTransport(minLevel: LevitLogLevel.info),
///     LevitWebSocketTransport.connect('ws://127.0.0.1:9200/ws'),
///   ]),
/// );
/// ```
///
/// {@category Middleware & Monitoring}
class LevitMultiTransport extends LevitTransport {
  /// The list of active transports.
  final List<LevitTransport> transports;

  /// Creates a [LevitMultiTransport] that delegates to the provided [transports].
  LevitMultiTransport(this.transports);

  @override
  int get droppedEvents =>
      transports.fold(0, (sum, transport) => sum + transport.droppedEvents);
  Future<void> _all(FutureOr<void> Function(LevitTransport) operation) async {
    final failures = <AsyncError>[];
    for (final transport in transports) {
      try {
        await operation(transport);
      } catch (error, stack) {
        failures.add(AsyncError(error, stack));
      }
    }
    if (failures.isNotEmpty) throw LevitMonitorException(failures);
  }

  @override
  Future<void> send(LevitMonitorEvent event) {
    final frozen = event.freeze();
    return _all((transport) => transport.send(frozen));
  }

  @override
  Future<void> flush() => _all((transport) => transport.flush());
  @override
  Future<void> close() => _all((transport) => transport.close());

  @override
  Stream<void> get onConnect {
    // Surface a connect signal when any underlying transport reconnects.
    if (transports.isEmpty) return const Stream.empty();
    // Broadcast wrapper cancels upstream subscriptions in onCancel.
    // ignore: close_sinks
    final controller = StreamController<void>.broadcast();
    final subscriptions = <StreamSubscription>[];

    void onData(dynamic _) {
      if (!controller.isClosed) {
        controller.add(null);
      }
    }

    void onError(Object error, StackTrace stack) {
      if (!controller.isClosed) {
        controller.addError(error, stack);
      }
    }

    controller.onListen = () {
      for (final transport in transports) {
        subscriptions.add(
          transport.onConnect.listen(onData, onError: onError),
        );
      }
    };

    controller.onCancel = () async {
      final snapshot = List<StreamSubscription>.of(subscriptions);
      subscriptions.clear();
      for (final sub in snapshot) {
        try {
          await sub.cancel();
        } catch (_) {}
      }
    };

    return controller.stream;
  }
}
