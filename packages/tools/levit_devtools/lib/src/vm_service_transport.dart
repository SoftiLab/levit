import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';

/// Signature matching `dart:developer`'s `postEvent` for dependency injection
/// in tests.
///
/// {@category VM Service Protocol}
typedef LevitVmServicePostEvent = void Function(
    String eventKind, Map<Object?, Object?> eventData);

/// Signature matching `dart:developer`'s `registerExtension` for dependency
/// injection in tests.
///
/// {@category VM Service Protocol}
typedef LevitVmServiceRegisterExtension = void Function(
    String method, developer.ServiceExtensionHandler handler);

/// Stable Dart VM Service extension names and event constants shared between
/// `levit_devtools` and the Flutter DevTools extension UI.
///
/// {@category VM Service Protocol}
abstract final class LevitDevToolsProtocol {
  /// Wire schema version reported by `ext.levit.*` service extensions.
  static const int protocolVersion = 1;

  /// `dart:developer.postEvent` event kind carrying redacted
  /// [LevitEventEnvelope] JSON payloads.
  static const String eventKind = 'ext.levit.event';

  /// VM Service extension returning the current redacted [LevitMonitor.snapshot]
  /// and recent error summaries.
  static const String getSnapshotExtension = 'ext.levit.getSnapshot';

  /// VM Service extension returning filtered [LevitMonitor.history] envelopes.
  ///
  /// Accepts optional query parameters: `limit` (`1..2000`, default `200`),
  /// `category`, `type`, `scopeId`, `reactiveId`, and `sinceSeq`. Omit the cursor
  /// for recent events or use `nextSinceSeq` to page forward through retained
  /// history while `hasMore` is true. Batches are returned intact.
  static const String getHistoryExtension = 'ext.levit.getHistory';

  /// VM Service extension returning deterministic [LevitSnapshotDiagnostics]
  /// findings for the active runtime snapshot.
  ///
  /// Accepts optional `highListenerThreshold` (`1..100000`, defaulting to
  /// [LevitSnapshotDiagnostics.defaultHighListenerThreshold]). Returns a
  /// `ServiceExtensionResponse.error` if snapshot reconstruction fails.
  static const String getDiagnosticsExtension = 'ext.levit.getDiagnostics';
}

/// Read-only [LevitTransport] that streams redacted [LevitEventEnvelope]
/// payloads over `dart:developer.postEvent` and serves snapshot, history, and
/// diagnostics queries via `dart:developer.registerExtension`.
///
/// Works on Dart VM, Flutter mobile/desktop, and Flutter Web without opening
/// network sockets or managing local auth tokens.
///
/// {@category DevTools Integration}
class LevitVmServiceTransport extends LevitTransport {
  static final Set<String> _registeredExtensions = <String>{};
  static LevitVmServiceTransport? _activeTransport;

  final LevitVmServicePostEvent _postEvent;
  final LevitVmServiceRegisterExtension _registerExtension;
  final Map<String, dynamic>? Function() _readSnapshot;
  final List<LevitEventEnvelope> Function() _readHistory;
  final int Function() _readDroppedEvents;
  final ListQueue<Map<String, dynamic>> _recentErrors = ListQueue();

  /// Maximum error summaries retained for `ext.levit.getSnapshot` and
  /// `ext.levit.getDiagnostics`.
  final int maxRecentErrors;

  bool _closed = false;
  int _droppedEvents = 0;

  /// Creates a VM Service transport and registers the read-only `ext.levit.*`
  /// service extensions (idempotently per isolate).
  ///
  /// Constructing a new instance replaces the isolate's active VM Service
  /// transport target. [maxRecentErrors] defaults to `50` and throws a
  /// [RangeError] if `< 1`.
  ///
  /// On each [send], events arriving after [close] or throwing in `postEvent`
  /// increment [droppedEvents] without propagating errors. Receiving a
  /// `reactive_metadata` or `snapshot` envelope with `isSensitive: true`
  /// retroactively obfuscates matching entries in [recentErrors].
  ///
  /// Supply custom [postEvent], [registerExtension], [readSnapshot],
  /// [readHistory], or [readDroppedEvents] hooks only for testing.
  LevitVmServiceTransport({
    this.maxRecentErrors = 50,
    LevitVmServicePostEvent? postEvent,
    LevitVmServiceRegisterExtension? registerExtension,
    Map<String, dynamic>? Function()? readSnapshot,
    List<LevitEventEnvelope> Function()? readHistory,
    int Function()? readDroppedEvents,
  })  : _postEvent = postEvent ?? developer.postEvent,
        _registerExtension = registerExtension ?? developer.registerExtension,
        _readSnapshot = readSnapshot ?? (() => LevitMonitor.snapshot),
        _readHistory = readHistory ?? (() => LevitMonitor.history),
        _readDroppedEvents =
            readDroppedEvents ?? (() => LevitMonitor.droppedEvents) {
    if (maxRecentErrors < 1) {
      throw RangeError.value(maxRecentErrors, 'maxRecentErrors');
    }
    _activeTransport = this;
    _ensureExtensionsRegistered(customRegistrar: registerExtension != null);
  }

  /// Unmodifiable view of recent redacted error summaries captured by this
  /// transport.
  List<Map<String, dynamic>> get recentErrors =>
      List.unmodifiable(_recentErrors);

  @override
  int get droppedEvents => _droppedEvents;

  @override
  void send(LevitMonitorEvent event) {
    if (_closed) {
      _droppedEvents++;
      return;
    }
    final envelope = event.freeze().envelope;
    if (envelope.type == 'reactive_metadata' &&
        envelope.data['isSensitive'] == true) {
      _scrubRecentErrorsFor(envelope.data['reactiveId']);
    } else if (envelope.type == 'snapshot') {
      final state = envelope.data['state'];
      if (state is Map && state['variables'] is List) {
        for (final variable in state['variables'] as List) {
          if (variable is Map && variable['isSensitive'] == true) {
            _scrubRecentErrorsFor(variable['id']);
          }
        }
      }
    }
    final errorSummary = LevitSnapshotDiagnostics.extractErrorSummary(envelope);
    if (errorSummary != null) {
      if (_recentErrors.length == maxRecentErrors) {
        _recentErrors.removeFirst();
      }
      _recentErrors.add(errorSummary);
    }
    try {
      _postEvent(LevitDevToolsProtocol.eventKind, envelope.toJson());
    } catch (_) {
      _droppedEvents++;
    }
  }

  void _scrubRecentErrorsFor(Object? reactiveId) {
    if (reactiveId == null || _recentErrors.isEmpty) return;
    final idStr = reactiveId.toString();
    final updated = _recentErrors.map((entry) {
      if (entry['reactiveId']?.toString() != idStr) return entry;
      return <String, dynamic>{
        ...entry,
        if (entry.containsKey('error'))
          'error': LevitMonitor.obfuscate(entry['error']),
      };
    }).toList(growable: false);
    _recentErrors
      ..clear()
      ..addAll(updated);
  }

  @override
  Future<void> close() async {
    _closed = true;
    if (identical(_activeTransport, this)) {
      _activeTransport = null;
    }
  }

  void _ensureExtensionsRegistered({required bool customRegistrar}) {
    final handlers = <String, developer.ServiceExtensionHandler>{
      LevitDevToolsProtocol.getSnapshotExtension: _handleGetSnapshot,
      LevitDevToolsProtocol.getHistoryExtension: _handleGetHistory,
      LevitDevToolsProtocol.getDiagnosticsExtension: _handleGetDiagnostics,
    };
    for (final entry in handlers.entries) {
      if (customRegistrar || _registeredExtensions.add(entry.key)) {
        try {
          _registerExtension(entry.key, entry.value);
        } on ArgumentError {
          // Another instance in this isolate already registered the extension.
        }
      }
    }
  }

  static Future<developer.ServiceExtensionResponse> _handleGetSnapshot(
    String method,
    Map<String, String> parameters,
  ) async {
    final active = _activeTransport;
    if (active == null || active._closed) {
      return developer.ServiceExtensionResponse.result(
        jsonEncode({
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
        }),
      );
    }
    final snapshot = active._readSnapshot();
    final hints = buildFieldHints(
      LevitMonitorMiddleware.debugFieldOwners(),
      developer.Service.getObjectId,
    );
    return developer.ServiceExtensionResponse.result(
      jsonEncode({
        'attached': snapshot != null,
        'protocolVersion': LevitDevToolsProtocol.protocolVersion,
        'droppedEvents': active._readDroppedEvents(),
        'snapshot': snapshot,
        if (hints.isNotEmpty) 'fieldHints': hints,
        'recentErrors': active.recentErrors,
      }),
    );
  }

  static Future<developer.ServiceExtensionResponse> _handleGetHistory(
    String method,
    Map<String, String> parameters,
  ) async {
    final active = _activeTransport;
    if (active == null || active._closed) {
      return developer.ServiceExtensionResponse.result(
        jsonEncode({
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'events': const <Object>[],
        }),
      );
    }

    final limit = (int.tryParse(parameters['limit'] ?? '') ?? 200).clamp(
      1,
      2000,
    );
    final category = parameters['category'];
    final type = parameters['type'];
    final sinceSeq = int.tryParse(parameters['sinceSeq'] ?? '');

    final allHistory = active._readHistory();
    return developer.ServiceExtensionResponse.result(
      jsonEncode({
        'attached': true,
        'protocolVersion': LevitDevToolsProtocol.protocolVersion,
        'totalRetained': allHistory.length,
        'droppedEvents': active._readDroppedEvents(),
        ...LevitStateSnapshot.timelinePage(
          allHistory,
          limit: limit,
          sinceSeq: sinceSeq,
          category: category == '' ? null : category,
          type: type == '' ? null : type,
          scopeId: int.tryParse(parameters['scopeId'] ?? ''),
          reactiveId: int.tryParse(parameters['reactiveId'] ?? ''),
        ),
      }),
    );
  }

  static Future<developer.ServiceExtensionResponse> _handleGetDiagnostics(
    String method,
    Map<String, String> parameters,
  ) async {
    final active = _activeTransport;
    if (active == null || active._closed) {
      return developer.ServiceExtensionResponse.result(
        jsonEncode({
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'findings': const <Object>[],
        }),
      );
    }

    final rawSnapshot = active._readSnapshot();
    if (rawSnapshot == null) {
      return developer.ServiceExtensionResponse.result(
        jsonEncode({
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'findings': const <Object>[],
        }),
      );
    }

    final threshold = (int.tryParse(
              parameters['highListenerThreshold'] ?? '',
            ) ??
            LevitSnapshotDiagnostics.defaultHighListenerThreshold)
        .clamp(1, 100000);

    try {
      final rebuilt = LevitStateSnapshot();
      rebuilt.applyEnvelope(
        LevitEventEnvelope({
          'sessionId': 'devtools',
          'seq': 0,
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'type': 'snapshot',
          'category': 'system',
          'state': rawSnapshot,
        }),
      );

      final findings = LevitSnapshotDiagnostics.analyze(
        rebuilt,
        recentErrors: active.recentErrors,
        highListenerThreshold: threshold,
      );

      return developer.ServiceExtensionResponse.result(
        jsonEncode({
          'attached': true,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'findings': findings.map((f) => f.toJson()).toList(),
        }),
      );
    } catch (error) {
      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.extensionError,
        '$error',
      );
    }
  }
}

/// High-level bootstrap facade for connecting a running Dart or Flutter
/// application to the Levit Flutter DevTools extension.
///
/// {@category DevTools Integration}
abstract final class LevitDevTools {
  /// Whether a [LevitVmServiceTransport] is currently active in this isolate.
  static bool get isAttached =>
      LevitVmServiceTransport._activeTransport != null &&
      !LevitVmServiceTransport._activeTransport!._closed;

  /// Samples local attachment, native VM service availability and built-in
  /// WebSocket readiness independently. Does not enable monitoring or expose
  /// connection details. A web debug proxy is not a native VM service.
  static Future<
      ({
        bool monitoring,
        bool devToolsAttached,
        bool vmServiceAvailable,
        List<bool> webSocketConnections
      })> status() async {
    var available = false;
    if (!const bool.fromEnvironment('dart.vm.product')) {
      try {
        available = (await developer.Service.getInfo()
                    .timeout(const Duration(seconds: 1)))
                .serverUri !=
            null;
      } catch (_) {
        // Runtimes without a service cannot supply an endpoint.
      }
    }
    return (
      monitoring: LevitMonitor.isAttached,
      devToolsAttached: isAttached,
      vmServiceAvailable: available,
      webSocketConnections: LevitMonitor.webSocketConnections
    );
  }

  /// Attaches [LevitMonitor] with a [LevitVmServiceTransport] (plus optional
  /// [extraTransports]) so Flutter DevTools can inspect live runtime state.
  ///
  /// Automatically a no-op in release builds (`dart.vm.product == true`) unless
  /// [allowInRelease] is explicitly set to `true`.
  ///
  /// Parameters:
  /// - [historyCapacity]: Retained event ring capacity (defaults to `500`).
  /// - [maxPendingEvents]: Bounded delivery queue depth (defaults to `1024`).
  /// - [maxRecentErrors]: Bounded error ring size for DevTools diagnostics
  ///   (defaults to `50`; throws [RangeError] if `< 1`).
  /// - [includeStackTrace]: Whether reactive error envelopes include stack
  ///   traces (defaults to `false`).
  /// - [enableWorkerStatistics]: Opt-in worker firing counters (defaults to
  ///   `false`).
  /// - [extraTransports]: Additional transports attached alongside DevTools
  ///   (for example `LevitWebSocketTransport` for `levit_mcp`). In release
  ///   builds where attachment is skipped, any eagerly constructed transports
  ///   passed here are closed immediately so sockets, timers, and file handles
  ///   do not leak. Prefer [extraTransportsBuilder] to avoid constructing them
  ///   at all in release builds.
  /// - [extraTransportsBuilder]: Lazily builds additional transports only when
  ///   attachment is enabled (never invoked in `dart.vm.product` builds unless
  ///   [allowInRelease] is `true`).
  /// - [allowInRelease]: Permits attaching in release (`dart.vm.product`)
  ///   builds when explicitly `true` (defaults to `false`).
  ///
  /// If [LevitMonitor.attach] throws, the newly created
  /// [LevitVmServiceTransport] and any transports returned by
  /// [extraTransportsBuilder] are closed before rethrowing.
  static Future<void> attach({
    int historyCapacity = 500,
    int maxPendingEvents = 1024,
    int maxRecentErrors = 50,
    bool includeStackTrace = false,
    bool enableWorkerStatistics = false,
    List<LevitTransport> extraTransports = const [],
    List<LevitTransport> Function()? extraTransportsBuilder,
    bool allowInRelease = false,
  }) =>
      attachForBuildMode(
        isProduct: const bool.fromEnvironment('dart.vm.product'),
        historyCapacity: historyCapacity,
        maxPendingEvents: maxPendingEvents,
        maxRecentErrors: maxRecentErrors,
        includeStackTrace: includeStackTrace,
        enableWorkerStatistics: enableWorkerStatistics,
        extraTransports: extraTransports,
        extraTransportsBuilder: extraTransportsBuilder,
        allowInRelease: allowInRelease,
      );

  /// Detaches [LevitMonitor] and closes all attached transports (including the
  /// active DevTools transport and any `extraTransports`).
  static Future<void> detach() => LevitMonitor.detach();
}

/// Internal build-mode implementation of [LevitDevTools.attach] so unit tests
/// can verify release-build transport handling directly.
Future<void> attachForBuildMode({
  required bool isProduct,
  int historyCapacity = 500,
  int maxPendingEvents = 1024,
  int maxRecentErrors = 50,
  bool includeStackTrace = false,
  bool enableWorkerStatistics = false,
  List<LevitTransport> extraTransports = const [],
  List<LevitTransport> Function()? extraTransportsBuilder,
  bool allowInRelease = false,
}) async {
  if (isProduct && !allowInRelease) {
    for (final extra in extraTransports) {
      try {
        await extra.close();
      } catch (_) {}
    }
    return;
  }
  final builtExtras =
      extraTransportsBuilder?.call() ?? const <LevitTransport>[];
  final transport = LevitVmServiceTransport(maxRecentErrors: maxRecentErrors);
  try {
    await LevitMonitor.attach(
      transports: [transport, ...extraTransports, ...builtExtras],
      historyCapacity: historyCapacity,
      maxPendingEvents: maxPendingEvents,
      includeStackTrace: includeStackTrace,
      enableWorkerStatistics: enableWorkerStatistics,
    );
  } catch (_) {
    await transport.close();
    for (final extra in builtExtras) {
      try {
        await extra.close();
      } catch (_) {}
    }
    rethrow;
  }
}

/// Encodes VM field hints for resolvable owners. Stops looking up objects
/// if the runtime does not support object IDs, retaining earlier matches.
Map<String, Map<String, int>> buildFieldHints(
  Map<Object, Map<int, int>> owners,
  String? Function(Object) objectId,
) {
  final hints = <String, Map<String, int>>{};
  for (final entry in owners.entries) {
    try {
      final id = objectId(entry.key);
      if (id != null) {
        hints[id] =
            entry.value.map((hash, id) => MapEntry(hash.toString(), id));
      }
    } on UnsupportedError {
      break;
    }
  }
  return hints;
}
