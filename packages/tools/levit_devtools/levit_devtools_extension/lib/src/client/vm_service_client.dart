import 'dart:async';

import 'package:devtools_extensions/devtools_extensions.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';
import 'package:vm_service/vm_service.dart' as vm;

import 'devtools_client.dart';
import 'field_names.dart';

/// Live [LevitDevToolsClient] backed by `devtools_extensions`'s [serviceManager].
///
/// Extends [LevitController] with [LevitTasksMixin] so VM Service stream
/// rebinding is serialized via `runLatest` and all listeners/streams are
/// disposed deterministically by the owning [LScope].
class VmServiceLevitClient extends LevitController
    with LevitTasksMixin
    implements LevitDevToolsClient {
  late final StreamController<LevitEventEnvelope> _eventsController;
  late final StreamController<bool> _connectionController;

  StreamSubscription<vm.Event>? _extensionSub;

  @override
  void onInit() {
    super.onInit();
    _eventsController = own(StreamController<LevitEventEnvelope>.broadcast());
    _connectionController = own(StreamController<bool>.broadcast());

    serviceManager.connectedState.addListener(_onConnectionChanged);
    own(() => serviceManager.connectedState.removeListener(
          _onConnectionChanged,
        ));

    serviceManager.isolateManager.selectedIsolate.addListener(
      _onConnectionChanged,
    );
    own(() => serviceManager.isolateManager.selectedIsolate.removeListener(
          _onConnectionChanged,
        ));

    own(() {
      final sub = _extensionSub;
      _extensionSub = null;
      return sub?.cancel();
    });

    unawaited(_bindEventStream());
  }

  @override
  Stream<LevitEventEnvelope> get events => _eventsController.stream;

  @override
  Stream<bool> get connectionChanges => _connectionController.stream;

  void _onConnectionChanged() {
    if (isClosing || isClosed) return;
    final connected = serviceManager.connectedState.value.connected;
    if (!_connectionController.isClosed) {
      _connectionController.add(connected);
    }
    if (connected) {
      unawaited(_bindEventStream());
    } else {
      final sub = _extensionSub;
      _extensionSub = null;
      if (sub != null) {
        unawaited(sub.cancel());
      }
    }
  }

  Future<void> _bindEventStream() async {
    if (isClosing || isClosed) return;
    await runLatestOrNull('bind-stream', (task) async {
      final service = serviceManager.service;
      if (service == null || task.isCancelled) return;

      await _extensionSub?.cancel();
      _extensionSub = null;

      try {
        await service.streamListen(vm.EventStreams.kExtension);
      } catch (_) {
        // Stream may already be subscribed by DevTools host.
      }

      if (task.isCancelled || isClosing || isClosed) return;
      _extensionSub = service.onExtensionEvent.listen((vm.Event event) {
        if (isClosing ||
            isClosed ||
            event.isolate?.id != _selectedIsolateId() ||
            event.extensionKind != LevitDevToolsProtocol.eventKind) {
          return;
        }
        final raw = event.extensionData?.data;
        if (raw == null) return;
        try {
          final envelope = LevitEventEnvelope(Map<String, dynamic>.from(raw));
          if (!_eventsController.isClosed) {
            _eventsController.add(envelope);
          }
        } catch (_) {
          // Ignore malformed frames without disrupting live inspection.
        }
      });
    });
  }

  String? _selectedIsolateId() =>
      serviceManager.isolateManager.selectedIsolate.value?.id;

  @override
  Future<LevitRemoteSnapshotResult> fetchSnapshot() async {
    final service = serviceManager.service;
    final isolateId = _selectedIsolateId();
    if (service == null || isolateId == null) {
      return const LevitRemoteSnapshotResult.unattached();
    }

    try {
      final response = await service.callServiceExtension(
        LevitDevToolsProtocol.getSnapshotExtension,
        isolateId: isolateId,
      );
      final json = response.json;
      if (json == null || json['attached'] != true) {
        return const LevitRemoteSnapshotResult.unattached();
      }
      final rawSnap = json['snapshot'];
      final rawErrors = json['recentErrors'];
      return LevitRemoteSnapshotResult(
        attached: true,
        inferredNames: await inferFieldNames(
            json['fieldHints'], (id) => service.getObject(isolateId, id)),
        snapshot: rawSnap is Map ? Map<String, dynamic>.from(rawSnap) : null,
        recentErrors: rawErrors is List
            ? rawErrors
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const [],
        droppedEvents: (json['droppedEvents'] as num?)?.toInt() ?? 0,
      );
    } on vm.RPCError catch (error) {
      if (error.code == vm.RPCErrorKind.kMethodNotFound.code ||
          error.message.contains('Extension') ||
          error.message.contains('not found')) {
        return const LevitRemoteSnapshotResult.unattached();
      }
      rethrow;
    }
  }

  @override
  Future<List<LevitEventEnvelope>> fetchHistory({int limit = 500}) async {
    final service = serviceManager.service;
    final isolateId = _selectedIsolateId();
    if (service == null || isolateId == null) return const [];

    try {
      final response = await service.callServiceExtension(
        LevitDevToolsProtocol.getHistoryExtension,
        isolateId: isolateId,
        args: {'limit': '$limit'},
      );
      final json = response.json;
      if (json == null || json['attached'] != true) return const [];
      final rawEvents = json['events'];
      if (rawEvents is! List) return const [];
      final envelopes = <LevitEventEnvelope>[];
      for (final item in rawEvents) {
        if (item is! Map) continue;
        try {
          envelopes.add(LevitEventEnvelope(Map<String, dynamic>.from(item)));
        } catch (_) {
          // Skip individual malformed envelopes instead of discarding history.
        }
      }
      return envelopes;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> dispose() async => await onClose();
}
