import 'dart:convert';
import 'dart:developer' as developer;

import 'package:levit/levit.dart';
import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_devtools/src/vm_service_transport.dart'
    show buildFieldHints;
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart'
    show LevitStateSnapshot, LevitFrozenMonitorEvent;
import 'package:test/test.dart';

import 'fixtures/inspector_events.dart';

void main() {
  test('field hints skip unresolved owners and stop when IDs are unsupported',
      () {
    final resolved = Object();
    final missing = Object();
    final unsupported = Object();
    final unvisited = Object();
    final lookups = <Object>[];
    final hints = buildFieldHints({
      missing: {1: 11},
      resolved: {2: 22, 3: 33},
      unsupported: {4: 44},
      unvisited: {5: 55},
    }, (owner) {
      lookups.add(owner);
      if (owner == missing) return null;
      if (owner == unsupported) throw UnsupportedError('object IDs');
      return 'objects/42';
    });
    expect(lookups, [missing, resolved, unsupported]);
    expect(hints, {
      'objects/42': {'2': 22, '3': 33},
    });
  });

  tearDown(() async {
    await LevitDevTools.detach();
    await Levit.reset(force: true);
    Levit.disableAutoLinking();
  });

  group('LevitVmServiceTransport and LevitDevTools', () {
    test('diagnostics report the failed factory and its pending cleanup',
        () async {
      final handlers = <String, developer.ServiceExtensionHandler>{};
      final snapshot = LevitStateSnapshot();
      final transport = LevitVmServiceTransport(
        registerExtension: (method, handler) => handlers[method] = handler,
        readSnapshot: snapshot.toJson,
        postEvent: (_, __) {},
      );
      await LevitMonitor.attach(transport: transport);
      for (final row in [pendingFactory, failedEditor]) {
        final event = LevitEventEnvelope(row);
        snapshot.applyEnvelope(event);
        transport.send(LevitFrozenMonitorEvent(event));
      }
      const method = LevitDevToolsProtocol.getDiagnosticsExtension;
      final response = await handlers[method]!(method, const {});
      final findings = jsonDecode(response.result!)['findings'] as List;
      expect(findings.first['code'], 'pending_initializations');
      expect(
          findings
              .first['details']['scopes'].single['registrations'].single['key'],
          'Editor#default');
      expect(findings.last['code'], 'recent_errors');
      expect(findings.last['details']['recent'], [failedEditorSummary]);
    });

    test('history pages advance in order and match progress and batches',
        () async {
      final handlers = <String, developer.ServiceExtensionHandler>{};
      final source =
          [pendingFactory, quantityBatch].map(LevitEventEnvelope.new).toList();
      final transport = LevitVmServiceTransport(
        registerExtension: (method, handler) => handlers[method] = handler,
        readHistory: () => source,
        postEvent: (_, __) {},
      );
      await LevitMonitor.attach(transport: transport);
      Future<Map> query(Map<String, String> args) async {
        const method = LevitDevToolsProtocol.getHistoryExtension;
        final response = await handlers[method]!(method, args);
        return jsonDecode(response.result!) as Map;
      }

      final page = await query({'sinceSeq': '0', 'limit': '1'});
      expect(page['events'], [pendingFactory]);
      expect(page['hasMore'], isTrue);
      expect((await query({'sinceSeq': '${page['nextSinceSeq']}'}))['events'],
          [quantityBatch]);
      expect((await query({'scopeId': '7'}))['events'], [pendingFactory]);
      expect((await query({'reactiveId': '42'}))['events'], [quantityBatch]);
    });

    test(
      'streams redacted events and serves snapshot, history, and diagnostics',
      () async {
        final posted = <(String, Map<Object?, Object?>)>[];
        final handlers = <String, developer.ServiceExtensionHandler>{};

        final transport = LevitVmServiceTransport(
          postEvent: (kind, data) => posted.add((kind, data)),
          registerExtension: (method, handler) => handlers[method] = handler,
        );

        await LevitMonitor.attach(transport: transport, historyCapacity: 50);

        final scope = Levit.createScope('checkout');
        final secret = LxVar(
          'super-secret-token',
          isSensitive: true,
        ).named('token');
        final count = 1.lx.named('count');
        count.value = 2;
        LevitMonitor.logError('checkout failed', error: 'Timeout');

        await LevitMonitor.flush();

        expect(posted, isNotEmpty);
        expect(
          posted.every((entry) => entry.$1 == LevitDevToolsProtocol.eventKind),
          isTrue,
        );
        // Sensitive values must remain redacted in posted events.
        final serializedEvents = jsonEncode(posted.map((e) => e.$2).toList());
        expect(serializedEvents, isNot(contains('super-secret-token')));

        // Query snapshot extension.
        final snapResponse =
            await handlers[LevitDevToolsProtocol.getSnapshotExtension]!(
                'ext.levit.getSnapshot', const {});
        final snapPayload =
            jsonDecode(snapResponse.result!) as Map<String, dynamic>;
        expect(snapPayload['attached'], isTrue);
        expect(snapPayload['protocolVersion'], 1);
        expect(snapPayload['snapshot'], isA<Map<String, dynamic>>());
        expect(snapPayload['recentErrors'], isNotEmpty);

        // Query history extension with category filter.
        final historyResponse =
            await handlers[LevitDevToolsProtocol.getHistoryExtension]!(
                'ext.levit.getHistory', {
          'category': 'state',
          'limit': '10',
        });
        final historyPayload =
            jsonDecode(historyResponse.result!) as Map<String, dynamic>;
        expect(historyPayload['attached'], isTrue);
        final events = (historyPayload['events'] as List).cast<Map>();
        expect(events, isNotEmpty);
        expect(events.every((e) => e['category'] == 'state'), isTrue);

        // Query diagnostics extension (unowned reactives + recent errors).
        final diagResponse =
            await handlers[LevitDevToolsProtocol.getDiagnosticsExtension]!(
                'ext.levit.getDiagnostics', const {});
        final diagPayload =
            jsonDecode(diagResponse.result!) as Map<String, dynamic>;
        final codes = (diagPayload['findings'] as List)
            .cast<Map>()
            .map((f) => f['code'])
            .toSet();
        expect(codes, containsAll(['unowned_reactives', 'recent_errors']));

        await secret.dispose();
        await count.dispose();
        await scope.dispose();
      },
    );

    test(
      'reports attached: false after detach and supports re-attaching cleanly',
      () async {
        final handlers = <String, developer.ServiceExtensionHandler>{};
        final transport = LevitVmServiceTransport(
          postEvent: (_, __) {},
          registerExtension: (method, handler) => handlers[method] = handler,
        );
        await LevitMonitor.attach(transport: transport, historyCapacity: 10);
        expect(LevitDevTools.isAttached, isTrue);

        await LevitDevTools.detach();
        expect(LevitDevTools.isAttached, isFalse);

        final snapResponse =
            await handlers[LevitDevToolsProtocol.getSnapshotExtension]!(
                'ext.levit.getSnapshot', const {});
        final snapPayload =
            jsonDecode(snapResponse.result!) as Map<String, dynamic>;
        expect(snapPayload, {
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
        });

        // Re-attaching via facade succeeds without duplicate extension errors.
        await LevitDevTools.attach();
        expect(LevitDevTools.isAttached, isTrue);
        await LevitDevTools.attach();
        expect(LevitDevTools.isAttached, isTrue);
      },
    );

    test(
      'drops events after close and handles postEvent errors safely',
      () async {
        var shouldThrow = true;
        final transport = LevitVmServiceTransport(
          postEvent: (_, __) {
            if (shouldThrow) throw StateError('transport unavailable');
          },
          registerExtension: (_, __) {},
        );
        await LevitMonitor.attach(transport: transport);
        LevitMonitor.logInfo('first');
        await LevitMonitor.flush();
        final dropsBeforeClose = transport.droppedEvents;
        expect(dropsBeforeClose, greaterThanOrEqualTo(1));

        shouldThrow = false;
        await transport.close();
        expect(LevitDevTools.isAttached, isFalse);

        // Direct send after close increments droppedEvents without posting.
        transport.send(
          LevitLogEvent(
            sessionId: 'test',
            level: LevitLogLevel.info,
            data: 'after-close',
          ),
        );
        expect(transport.droppedEvents, dropsBeforeClose + 1);
      },
    );

    test(
      'validates maxRecentErrors, evicts oldest errors, and ignores duplicate extension registration',
      () async {
        expect(
          () => LevitVmServiceTransport(
            maxRecentErrors: 0,
            postEvent: (_, __) {},
            registerExtension: (_, __) {},
          ),
          throwsRangeError,
        );

        final transport = LevitVmServiceTransport(
          maxRecentErrors: 1,
          postEvent: (_, __) {},
          registerExtension: (method, _) {
            throw ArgumentError('Extension already registered: $method');
          },
        );
        await LevitMonitor.attach(transport: transport, historyCapacity: 10);

        LevitMonitor.logError('first error', error: 'E1');
        LevitMonitor.logError('second error', error: 'E2');
        await LevitMonitor.flush();

        expect(transport.recentErrors, hasLength(1));
        expect(transport.recentErrors.single['error'], 'E2');
      },
    );

    test(
      'filters history by sinceSeq, type, and limit, and reports detached responses',
      () async {
        final handlers = <String, developer.ServiceExtensionHandler>{};
        Map<String, dynamic>? currentSnapshot;
        final transport = LevitVmServiceTransport(
          postEvent: (_, __) {},
          registerExtension: (method, handler) => handlers[method] = handler,
          readSnapshot: () => currentSnapshot,
        );
        await LevitMonitor.attach(transport: transport, historyCapacity: 50);

        final snapshot =
            await handlers[LevitDevToolsProtocol.getSnapshotExtension]!(
                'ext.levit.getSnapshot', const {});
        expect(jsonDecode(snapshot.result!), {
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'snapshot': null,
          'droppedEvents': 0,
          'recentErrors': isEmpty,
        });

        final nullSnapDiag =
            await handlers[LevitDevToolsProtocol.getDiagnosticsExtension]!(
                'ext.levit.getDiagnostics', const {});
        final nullSnapPayload =
            jsonDecode(nullSnapDiag.result!) as Map<String, dynamic>;
        expect(nullSnapPayload, {
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'findings': isEmpty,
        });

        LevitMonitor.logInfo('msg-1');
        LevitMonitor.logInfo('msg-2');
        LevitMonitor.logInfo('msg-3');
        await LevitMonitor.flush();

        final allHistory = LevitMonitor.history;
        final firstLogSeq = allHistory.firstWhere((e) => e.type == 'log').seq;

        // Filter by sinceSeq, type, and slice to limit: 1.
        final filteredResp =
            await handlers[LevitDevToolsProtocol.getHistoryExtension]!(
                'ext.levit.getHistory', {
          'sinceSeq': '$firstLogSeq',
          'type': 'log',
          'limit': '1',
        });
        final filteredPayload =
            jsonDecode(filteredResp.result!) as Map<String, dynamic>;
        expect(filteredPayload['attached'], isTrue);
        final filteredEvents =
            (filteredPayload['events'] as List).cast<Map<String, dynamic>>();
        expect(filteredEvents, hasLength(1));
        expect(filteredEvents.single['type'], 'log');
        expect((filteredEvents.single['seq'] as int) > firstLogSeq, isTrue);

        // Detach and verify history and diagnostics both report attached: false.
        await LevitDevTools.detach();

        final detachedHistory =
            await handlers[LevitDevToolsProtocol.getHistoryExtension]!(
                'ext.levit.getHistory', const {});
        final detachedHistoryPayload =
            jsonDecode(detachedHistory.result!) as Map<String, dynamic>;
        expect(detachedHistoryPayload, {
          'attached': false,
          'protocolVersion': LevitDevToolsProtocol.protocolVersion,
          'events': isEmpty,
        });

        final detachedDiag =
            await handlers[LevitDevToolsProtocol.getDiagnosticsExtension]!(
                'ext.levit.getDiagnostics', const {});
        final detachedDiagPayload =
            jsonDecode(detachedDiag.result!) as Map<String, dynamic>;
        expect(detachedDiagPayload, nullSnapPayload);
      },
    );
  });
}
