import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class MockTransport extends LevitTransport {
  final List<LevitMonitorEvent> events = [];
  void Function(LevitMonitorEvent)? onSend;

  @override
  void send(LevitMonitorEvent event) {
    events.add(event);
    onSend?.call(event);
  }

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  Future<void> close() async {}
}

class TestController extends LevitController {
  @override
  Future<void> onInit() async {
    super.onInit();
  }
}

class TestControllerWithAsyncInit extends LevitController {
  @override
  Future<void> onInit() async {
    super.onInit();
    await Future.delayed(Duration(milliseconds: 10));
  }
}

class MockTransport1 extends LevitTransport {
  final List<LevitMonitorEvent> events = [];

  @override
  void send(LevitMonitorEvent event) {
    events.add(event);
  }

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  Future<void> close() async {}
}

class _Blocked extends LevitTransport {
  final release = Completer<void>();
  bool closed = false;
  @override
  Future<void> send(LevitMonitorEvent event) => release.future;
  @override
  Future<void> close() async {
    closed = true;
  }
}

class TestTransport extends LevitTransport {
  final List<dynamic> events = [];
  bool closeCalled = false;

  @override
  void send(LevitMonitorEvent event) {
    if (!closeCalled) {
      events.add(event);
    }
  }

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  Future<void> close() async {
    closeCalled = true;
  }
}

class _MixedTransport extends LevitTransport {
  final release = Completer<void>();
  final names = <String>[];
  @override
  FutureOr<void> send(LevitMonitorEvent event) {
    final name = event.toJson()['scopeName'] as String;
    names.add(name);
    if (name == 'second') return release.future;
  }
}

void main() {
  group('monitor middleware', () {
    group('LevitMonitorMiddleware', () {
      late LevitMonitorMiddleware middleware;
      late MockTransport transport;

      setUp(() {
        transport = MockTransport();
        middleware = LevitMonitorMiddleware(transport: transport);
        middleware.enable();
      });

      tearDown(() async {
        await middleware.close();
        await Levit.reset(force: true);
      });

      test('captures reactive registration', () async {
        final reactive = LxVar(0, name: 'test')..ownerId = 'owner';
        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'reactive_init')
            .first;
        expect(event.toJson()['reactiveId'], reactive.id.toString());
        expect(event.toJson()['name'], equals('test'));
        expect(
          transport.events
              .lastWhere(
                  (event) => event.toJson()['type'] == 'reactive_metadata')
              .toJson()['ownerId'],
          'owner',
        );
      });

      test('captures state changes', () async {
        final reactive = 0.lx.named('r');
        reactive.value++;
        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'state_change')
            .first;
        expect(event.toJson()['reactiveId'], reactive.id.toString());
        expect(event.toJson()['name'], equals('r'));
        expect(event.toJson()['newValue'], equals('1'));
      });

      test('captures DI registration', () async {
        Levit.put(() => 'di_value', tag: 'di_test');
        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'di_register')
            .first;
        expect(event.toJson()['key'], contains('String_di_test'));
        expect(event.toJson()['scopeName'], equals('root'));
      });

      test('captures DI resolution', () async {
        Levit.lazyPut(() => 'di_value', tag: 'di_test');
        Levit.find<String>(tag: 'di_test');
        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'di_resolve')
            .first;
        expect(event.toJson()['key'], contains('String_di_test'));
      });

      test('updateTransport changes transport and settings', () async {
        final newTransport = MockTransport();

        await middleware.updateTransport(
          transport: newTransport,
          includeStackTrace: true,
        );

        expect(middleware.transport, same(newTransport));
        expect(middleware.includeStackTrace, isTrue);

        // Verify new transport receives events
        final reactive = 0.lx.named('new_transport_test');
        await Future.delayed(Duration.zero);

        expect(newTransport.events, isNotEmpty);
        expect(reactive.value, 0);
      });

      test('captures batch events (sync)', () async {
        final rx1 = 0.lx;
        final rx2 = 0.lx;

        Lx.batch(() {
          rx1.value = 1;
          rx2.value = 2;
        });

        await Future.delayed(Duration.zero);

        final batchEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'batch',
        );
        expect(batchEvents, isNotEmpty);
        expect(batchEvents.first.toJson()['count'], 2);
      });

      test('captures batch events (async)', () async {
        final rx1 = 0.lx;
        final rx2 = 0.lx;

        await Lx.batchAsync(() async {
          rx1.value = 1;
          await Future.delayed(Duration(milliseconds: 10));
          rx2.value = 2;
        });

        await Future.delayed(Duration.zero);

        final batchEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'batch',
        );
        expect(batchEvents, isNotEmpty);
      });

      test(
        'batch boundaries include sync errors and exclude returned async work',
        () async {
          final source = 0.lx;
          final batchesDelivered = Completer<void>();
          var delivered = 0;
          transport.onSend = (event) {
            if (event.toJson()['type'] == 'batch' && ++delivered == 2) {
              batchesDelivered.complete();
            }
          };
          expect(
            () => Lx.batch(() {
              source.value = 1;
              throw StateError('batch');
            }),
            throwsStateError,
          );
          final release = Completer<void>();
          final work = Lx.batch(() {
            source.value = 2;
            return release.future.then((_) => source.value = 3);
          });
          await batchesDelivered.future;
          expect(
            transport.events
                .where((event) => event.toJson()['type'] == 'batch')
                .length,
            2,
          );
          release.complete();
          await work;
          source.dispose();
        },
      );

      test('captures DI deletion', () async {
        Levit.put(() => 'value_to_delete', tag: 'delete_test');
        await Future.delayed(Duration.zero);

        Levit.delete<String>(tag: 'delete_test', force: true);
        await Future.delayed(Duration.zero);

        final deleteEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'di_delete',
        );
        expect(deleteEvents, isNotEmpty);
        expect(
          deleteEvents.first.toJson()['key'],
          contains('String_delete_test'),
        );
      });

      test('captures DI instance creation', () async {
        Levit.put(() => 'created_instance', tag: 'create_test');
        await Future.delayed(Duration.zero);

        final createEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'di_instance_create',
        );
        expect(createEvents, isNotEmpty);
        expect(
          createEvents.first.toJson()['key'],
          contains('String_create_test'),
        );
      });

      test('captures DI instance init', () async {
        // Register controller with DI to trigger init event
        Levit.put(() => TestController(), tag: 'test_controller');
        await Future.delayed(Duration.zero);

        final initEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'di_instance_init',
        );
        expect(initEvents, isNotEmpty);
      });

      test('captures graph change events', () async {
        final source = 0.lx;
        final computed = LxComputed(() => source.value * 2);

        // Trigger computation to establish dependency
        final _ = computed.value;
        await Future.delayed(Duration.zero);

        final graphEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'graph_change',
        );
        expect(graphEvents, isNotEmpty);
      });

      test('captures reactive dispose events', () async {
        final reactive = 0.lx.named('disposable');
        await Future.delayed(Duration.zero);

        reactive.dispose();
        await Future.delayed(Duration.zero);

        final disposeEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'reactive_dispose',
        );
        expect(disposeEvents, isNotEmpty);
        expect(disposeEvents.first.toJson()['name'], 'disposable');
      });

      test('onDependencyInit captures instance information', () async {
        // Create a controller with async onInit to trigger onDependencyInit
        final controller = TestControllerWithAsyncInit();
        Levit.put(() => controller, tag: 'async_init_test');

        await Future.delayed(Duration(milliseconds: 100));

        final initEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'di_instance_init',
        );
        expect(initEvents, isNotEmpty);

        // Verify instance is captured
        final event = initEvents.firstWhere(
          (e) => e.toJson()['key'].contains('TestControllerWithAsyncInit'),
          orElse: () => initEvents.first,
        );
        expect(event.toJson()['instance'], isNotNull);
      });

      test('reactive errors omit stack trace by default', () async {
        final reactive = 0.lx.named('stack-less');
        reactive.addListener(() {
          throw StateError('boom');
        });

        expect(() => reactive.value = 1, throwsStateError);
        await Future<void>.delayed(Duration.zero);

        final errorEvent = transport.events
            .where((event) => event.toJson()['type'] == 'reactive_error')
            .first;
        expect(errorEvent.toJson()['stack'], isNull);
      });

      test('reactive errors include stack trace when enabled', () async {
        await middleware.updateTransport(includeStackTrace: true);
        transport.events.clear();

        final reactive = 0.lx.named('with_stack');
        reactive.addListener(() {
          throw StateError('boom');
        });

        expect(() => reactive.value = 1, throwsStateError);
        await Future<void>.delayed(Duration.zero);

        final errorEvent = transport.events
            .where((event) => event.toJson()['type'] == 'reactive_error')
            .first;
        expect(errorEvent.toJson()['stack'], isNotNull);
      });
    });
  });

  group('monitor listener', () {
    group('LevitMonitorMiddleware Listeners', () {
      late LevitMonitorMiddleware middleware;
      late MockTransport1 transport;

      setUp(() {
        transport = MockTransport1();
        middleware = LevitMonitorMiddleware(transport: transport);
        middleware.enable();
      });

      tearDown(() {
        middleware.disable();
      });

      test('captures listener added event with context', () async {
        final reactive = 0.lx;
        final ctx = const LxListenerContext(
          type: 'Test',
          id: 1,
          data: {'test_key': 'test_value'},
        );

        LxSpi.runWithContext(ctx, () {
          reactive.addListener(() {});
        });

        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'listener_add')
            .first;
        expect(event.toJson()['reactiveId'], equals(reactive.id.toString()));
        expect(event.toJson()['context'], equals(ctx.toJson()));
      });

      test('captures listener removed event with context', () async {
        final reactive = 0.lx;
        void listener() {}
        final addCtx = const LxListenerContext(
          type: 'Test',
          id: 1,
          data: {'ctx': 'add'},
        );

        LxSpi.runWithContext(addCtx, () {
          reactive.addListener(listener);
        });

        await Future.delayed(Duration.zero);
        transport.events.clear();

        final removeCtx = const LxListenerContext(
          type: 'Test',
          id: 2,
          data: {'ctx': 'remove'},
        );
        LxSpi.runWithContext(removeCtx, () {
          reactive.removeListener(listener);
        });

        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'listener_remove')
            .first;
        expect(event.toJson()['reactiveId'], equals(reactive.id.toString()));
        expect(event.toJson()['context'], equals(removeCtx.toJson()));
      });

      test('captures partial context when runWithContext is nested', () async {
        final reactive = 0.lx;
        final outerCtx = const LxListenerContext(type: 'Outer', id: 1);
        final innerCtx = const LxListenerContext(type: 'Inner', id: 2);

        LxSpi.runWithContext(outerCtx, () {
          LxSpi.runWithContext(innerCtx, () {
            reactive.addListener(() {});
          });
        });

        await Future.delayed(Duration.zero);

        final event = transport.events
            .where((event) => event.toJson()['type'] == 'listener_add')
            .first;
        // Should capture the immediate context (inner)
        // Note: Current implementation replaces context, doesn't merge.
        expect(event.toJson()['context'], equals(innerCtx.toJson()));
        expect(event.toJson()['context']?['type'], equals('Inner'));
      });
    });
  });

  group('monitor close has listener', () {
    test('close drains the admitted send before closing its transport',
        () async {
      final transport = _Blocked();
      final middleware = LevitMonitorMiddleware(transport: transport)..enable();
      final value = 0.lx;
      value.value = 1;
      final closed = middleware.close();
      await Future<void>.delayed(Duration.zero);
      expect(transport.closed, isFalse);
      transport.release.complete();
      await closed;
      expect(transport.closed, isTrue);
      await value.dispose();
    });
  });

  group('monitor close', () {
    group('LevitMonitorMiddleware close()', () {
      test('close() cleans up resources properly', () async {
        final transport = TestTransport();
        final middleware = LevitMonitorMiddleware(transport: transport);

        // Enable middleware
        middleware.enable();

        // Create some events
        final reactive = 0.lx.named('test');
        reactive.value = 1;

        await Future.delayed(Duration(milliseconds: 50));

        // Verify events were sent
        expect(transport.events.isNotEmpty, true);

        // Close middleware
        await middleware.close();

        // Verify transport was closed
        expect(transport.closeCalled, true);

        // Further events should not be sent
        final eventCountBefore = transport.events.length;
        reactive.value = 2;

        await Future.delayed(Duration(milliseconds: 50));

        // Event count should not increase after close
        expect(transport.events.length, eventCountBefore);

        Levit.reset(force: true);
      });

      test('close() can be called multiple times safely', () async {
        final transport = TestTransport();
        final middleware = LevitMonitorMiddleware(transport: transport);

        middleware.enable();

        // Call close multiple times
        await middleware.close();
        await middleware.close();
        await middleware.close();

        expect(transport.closeCalled, true);
      });
    });
  });

  group('monitor mixed delivery', () {
    test(
      'synchronous sends preserve order around asynchronous sends and close',
      () async {
        final transport = _MixedTransport();
        final monitor = LevitMonitorMiddleware(transport: transport)..enable();
        monitor.onScopeCreate(1, 'first', null);
        monitor.onScopeCreate(2, 'second', null);
        monitor.onScopeCreate(3, 'third', null);
        var finished = false;
        final closing = monitor.close().then((_) => finished = true);
        await Future<void>.delayed(Duration.zero);
        expect(transport.names, ['first', 'second']);
        expect(finished, isFalse);
        transport.release.complete();
        await closing;
        expect(transport.names, ['first', 'second', 'third']);
        expect(finished, isTrue);
      },
    );
  });
}
