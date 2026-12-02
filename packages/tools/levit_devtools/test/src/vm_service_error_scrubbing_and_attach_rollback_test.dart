import 'dart:developer' as developer;

import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

LevitFrozenMonitorEvent _frozen(Map<String, dynamic> data) =>
    LevitFrozenMonitorEvent(LevitEventEnvelope(data));

void main() {
  group('LevitVmServiceTransport error scrubbing and attach rollback', () {
    tearDown(() async {
      await LevitDevTools.detach();
    });

    test(
      'scrubs retained recentErrors when sensitivity arrives via metadata or snapshot',
      () async {
        final posted = <Map<Object?, Object?>>[];
        final transport = LevitVmServiceTransport(
          postEvent: (_, data) => posted.add(data),
          registerExtension: (_, __) {},
          readSnapshot: () => null,
          readHistory: () => const [],
          readDroppedEvents: () => 0,
        );
        try {
          transport.send(
            _frozen({
              'sessionId': 's1',
              'seq': 1,
              'type': 'reactive_error',
              'category': 'state',
              'timestamp': '2026-01-01T00:00:00Z',
              'reactiveId': 11,
              'name': 'secretField',
              'error': 'leaked-secret',
              'stackTrace': '#0 trace',
            }),
          );
          expect(transport.recentErrors.single['error'], 'leaked-secret');

          transport.send(
            _frozen({
              'sessionId': 's1',
              'seq': 2,
              'type': 'reactive_metadata',
              'category': 'state',
              'timestamp': '2026-01-01T00:00:01Z',
              'reactiveId': 11,
              'isSensitive': true,
            }),
          );
          expect(transport.recentErrors.single['error'], '***');

          transport.send(
            _frozen({
              'sessionId': 's1',
              'seq': 3,
              'type': 'reactive_error',
              'category': 'state',
              'timestamp': '2026-01-01T00:00:02Z',
              'reactiveId': 12,
              'name': 'apiToken',
              'error': 'token-leak',
            }),
          );
          transport.send(
            _frozen({
              'sessionId': 's1',
              'seq': 4,
              'type': 'snapshot',
              'category': 'system',
              'timestamp': '2026-01-01T00:00:03Z',
              'state': {
                'variables': [
                  {'id': 12, 'name': 'apiToken', 'isSensitive': true},
                ],
              },
            }),
          );
          final tokenErr = transport.recentErrors.firstWhere(
            (e) => e['reactiveId'] == 12,
          );
          expect(tokenErr['error'], '***');
        } finally {
          await transport.close();
        }
      },
    );

    test(
      'clears active transport state if LevitMonitor.attach throws',
      () async {
        await expectLater(
          LevitDevTools.attach(historyCapacity: -1),
          throwsA(isA<RangeError>()),
        );
        expect(LevitDevTools.isAttached, isFalse);
      },
    );

    test(
      'getDiagnostics returns a ServiceExtensionResponse error when snapshot decoding fails',
      () async {
        final handlers = <String, developer.ServiceExtensionHandler>{};
        final transport = LevitVmServiceTransport(
          postEvent: (_, __) {},
          registerExtension: (method, handler) => handlers[method] = handler,
          readSnapshot: () => {'scopes': 'invalid-not-a-list'},
          readHistory: () => const [],
          readDroppedEvents: () => 0,
        );
        try {
          final handler =
              handlers[LevitDevToolsProtocol.getDiagnosticsExtension]!;
          final response = await handler(
            LevitDevToolsProtocol.getDiagnosticsExtension,
            const {},
          );
          expect(response.isError(), isTrue);
        } finally {
          await transport.close();
        }
      },
    );
  });
}
