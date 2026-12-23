import 'dart:async';
import 'package:test/test.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';

// Internal Mock Transport for this test
class MockTransport extends LevitTransport {
  final List<LevitMonitorEvent> sentEvents = [];

  @override
  Stream<void> get onConnect => const Stream.empty();

  @override
  void send(LevitMonitorEvent event) {
    sentEvents.add(event);
  }

  @override
  Future<void> close() async {}
}

class _RejectingMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet get onSet => (next, reactive, change) => (value) {
        if (value == -1) throw ArgumentError.value(value);
        next(value);
      };
}

void main() {
  group('LevitMonitor Error Tracking', () {
    late MockTransport transport;

    setUp(() async {
      transport = MockTransport();
      await LevitMonitor.attach(transport: transport);
    });

    tearDown(() async {
      await LevitMonitor.detach();
      LevitReactiveMiddleware.clear();
    });

    test('Captures LevitReactiveErrorEvent when listener throws', () async {
      final rx = 0.lx.named('fail_rx');

      rx.addListener(() {
        throw Exception('Listener Failure');
      });

      // The monitor observes the error, and the writer still receives it.
      expect(() => rx.value = 1, throwsException);

      // Wait for async StreamController in LevitMonitorMiddleware to process events
      await Future.delayed(Duration.zero);

      // Assertions
      final errorEvents = transport.sentEvents.where(
        (event) => event.toJson()['type'] == 'reactive_error',
      );
      expect(errorEvents, isNotEmpty);

      final errorEvent = errorEvents.first;
      expect(
        errorEvent.toJson()['error'].toString(),
        contains('Listener Failure'),
      );
      expect(errorEvent.toJson()['name'], equals('fail_rx'));
    });

    test('Buffer contains error event along with state change', () async {
      final rx = 0.lx;
      rx.addListener(() => throw 'Boom');

      expect(() => rx.value = 1, throwsA('Boom'));

      await Future.delayed(Duration.zero);

      expect(transport.sentEvents.length, greaterThanOrEqualTo(2));
      expect(
        transport.sentEvents.any((e) => e.toJson()['type'] == 'state_change'),
        isTrue,
      );
      expect(
        transport.sentEvents.any((e) => e.toJson()['type'] == 'reactive_error'),
        isTrue,
      );
    });
  });

  test('only writes that were applied are recorded when a write throws',
      () async {
    final transport = MockTransport();
    final middleware = LevitMonitorMiddleware(transport: transport)..enable();
    final rejecting = _RejectingMiddleware();
    Levit.addStateMiddleware(rejecting);
    addTearDown(() => Levit.removeStateMiddleware(rejecting));
    final rx = 0.lx;
    rx.addListener(() => throw StateError('listener'));
    expect(() => rx.value = 1, throwsStateError);
    expect(() => rx.value = -1, throwsArgumentError);
    await Future<void>.delayed(Duration.zero);
    expect(rx.value, 1);
    expect(
        transport.sentEvents
            .map((event) => event.toJson())
            .where((event) => event['type'] == 'state_change')
            .map((event) => '${event['newValue']}'),
        ['1']);
    await middleware.close();
    await rx.close();
  });

  test('a throwing filter holds events back without breaking the app',
      () async {
    final transport = MockTransport();
    LevitMonitor.setFilter((_) => throw StateError('filter'));
    addTearDown(() => LevitMonitor.setFilter(null));
    final middleware = LevitMonitorMiddleware(transport: transport)..enable();
    final rx = 0.lx;
    rx.value = 1;
    Levit.batch(() => rx.value = 2);
    expect(rx.value, 2);
    expect(middleware.droppedEvents, greaterThan(0));
    await expectLater(
      middleware.flush(),
      throwsA(isA<LevitMonitorException>().having(
          (error) => error.failures.first.error, 'failure', isStateError)),
    );
    expect(transport.sentEvents, isEmpty);
    await middleware.close().catchError((Object _) {});
    await rx.close();
  });

  test(
    'transport failures propagate through awaited flush and cleanup',
    () async {
      final middleware = LevitMonitorMiddleware(transport: _ThrowingTransport())
        ..enable();
      final rx = 0.lx;
      rx.value = 1;
      await expectLater(
        middleware.flush(),
        throwsA(isA<LevitMonitorException>()),
      );
      await expectLater(
        middleware.close(),
        throwsA(isA<LevitMonitorException>()),
      );
      await rx.close();
    },
  );
}

class _ThrowingTransport extends LevitTransport {
  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  void send(LevitMonitorEvent event) {
    throw StateError('transport failed');
  }

  @override
  Future<void> close() async {}
}
