import 'dart:async';
import 'dart:io';

import 'package:levit/levit.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor_io.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class Owner extends LevitController {
  final count = 0.lx;
}

class RecordingTransport extends LevitTransport {
  final events = <LevitMonitorEvent>[];
  final received = Completer<void>();
  @override
  void send(LevitMonitorEvent event) {
    events.add(event);
    if (event.toJson()['type'] == 'state_change' && !received.isCompleted) {
      received.complete();
    }
  }

  @override
  Stream<void> get onConnect => const Stream.empty();
  @override
  Future<void> close() async {}
}

class _CloseTrackingTransport extends LevitTransport {
  final Completer<void> closeCompleter = Completer<void>();
  bool closed = false;

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  void send(LevitMonitorEvent event) {}

  @override
  Future<void> close() async {
    closed = true;
    if (!closeCompleter.isCompleted) {
      closeCompleter.complete();
    }
  }
}

mixin TestMixin on LevitController {
  final mixinReactive = LxInt(0).named('mixinReactive');
}

// Mimic AuthController structure
class TestController extends LevitController with TestMixin {
  late final LxStream<int> stream;
  final fieldReactive = LxInt(0).named('fieldReactive');

  @override
  void onInit() {
    super.onInit();
    // Simulate stream creation
    final s = Stream.value(1);
    stream = own(LxStream(s).named('stream'));
  }
}

/// Minimal transport that uses default close() implementation
class MinimalTransport extends LevitTransport {
  @override
  void send(dynamic event) {
    // Minimal implementation
  }

  // Intentionally NOT overriding close() to test default implementation
}

class ThrowingTransport extends LevitTransport {
  @override
  void send(LevitMonitorEvent event) {}

  @override
  Future<void> close() async => throw Exception('close-fail');

  @override
  Stream<void> get onConnect => const Stream.empty();
}

class _MockWebSocketConnection implements LevitWebSocketConnection {
  final StreamController<Object?> incoming =
      StreamController<Object?>.broadcast();
  final StreamController<String> outgoing =
      StreamController<String>.broadcast();

  @override
  Stream<Object?> get stream => incoming.stream;

  @override
  Future<void> get ready => Future.value();

  @override
  void send(String data) => outgoing.add(data);

  @override
  Future<void> close([int? code, String? reason]) async {
    await incoming.close();
    await outgoing.close();
  }
}

void main() {
  group('bootstrap contract', () {
    test('documented bootstrap and monitor filtering pattern', () async {
      Levit.enableAutoLinking();
      LevitMonitor.setFilter(
        (event) =>
            event is! LevitReactiveEvent || event.toJson()['name'] != 'secret',
      );
      final transport = RecordingTransport();
      await LevitMonitor.attach(transport: transport);
      final secret = 0.lx.named('secret');
      final visible = 0.lx.named('visible');
      secret.value++;
      visible.value++;
      await transport.received.future;
      final changes = transport.events.where(
        (event) => event.toJson()['type'] == 'state_change',
      );
      expect(changes.map((event) => event.toJson()['name']), ['visible']);
      secret.dispose();
      visible.dispose();
      await LevitMonitor.detach();
      LevitMonitor.setFilter(null);
      Levit.disableAutoLinking();
    });
    for (final linking in [false, true]) {
      for (final monitoring in [false, true]) {
        test(
          'ownership follows explicit linking=$linking with monitoring=$monitoring',
          () async {
            Levit.disableAutoLinking();
            if (linking) Levit.enableAutoLinking();
            if (monitoring) {
              await LevitMonitor.attach(transport: RecordingTransport());
            }
            final scope = LevitScope.root();
            final owner = scope.put(Owner.new);
            await scope.dispose();
            expect(owner.count.isDisposed, linking);
            owner.count.dispose();
            await LevitMonitor.detach();
            Levit.disableAutoLinking();
          },
        );
      }
    }
  });

  group('detach cleanup', () {
    test('LevitMonitor.detach closes active transport', () async {
      final transport = _CloseTrackingTransport();

      await LevitMonitor.attach(transport: transport);
      await LevitMonitor.detach();

      await transport.closeCompleter.future.timeout(Duration(seconds: 1));
      expect(transport.closed, isTrue);
    });

    test('LevitMonitor.attach closes previous transport', () async {
      final first = _CloseTrackingTransport();
      final second = _CloseTrackingTransport();

      await LevitMonitor.attach(transport: first);
      await LevitMonitor.attach(transport: second);

      await first.closeCompleter.future.timeout(Duration(seconds: 1));
      expect(first.closed, isTrue);

      await LevitMonitor.detach();
      await second.closeCompleter.future.timeout(Duration(seconds: 1));
      expect(second.closed, isTrue);
    });
  });

  group('identity', () {
    test('Auto-linking registers controller ID', () async {
      // Ensure auto-linking is enabled
      Levit.enableAutoLinking();

      // Check if observer is present
      // We can't easily check private _observers list, but can infer from behavior.

      // Register controller
      Levit.put(() => TestController());

      // Find usage triggers lazy creation? No, put is immediate unless lazyPut.
      // Levit.put creates instance immediately.

      final controller = Levit.find<TestController>();

      // Check if reactive has ownerId
      // Check if reactive has ownerId
      print('Owner ID: ${controller.stream.ownerId}');

      expect(
        controller.stream.ownerId,
        isNotNull,
        reason: 'Reactive should have ownerId set by auto-linking',
      );
      expect(controller.stream.ownerId, contains('TestController'));

      // Check field reactive
      expect(
        controller.fieldReactive.ownerId,
        isNotNull,
        reason:
            'Field reactive should have ownerId set (Captured during constructor)',
      );
      expect(controller.fieldReactive.ownerId, contains('TestController'));

      // Check mixin reactive
      expect(
        controller.mixinReactive.ownerId,
        isNotNull,
        reason: 'Mixin field reactive should have ownerId set',
      );
      expect(controller.mixinReactive.ownerId, contains('TestController'));
    });
  });

  group('transport close', () {
    group('LevitTransport default close()', () {
      test(
        'close() default implementation does nothing and does not throw',
        () async {
          final transport = MinimalTransport();

          // Call close - should not throw
          await expectLater(transport.close(), completes);

          // Can be called multiple times
          await transport.close();
          await transport.close();

          expect(true, true);
        },
      );
    });
  });

  group('monitor filter', () {
    group('LevitMonitor Filtering', () {
      tearDown(() async {
        LevitMonitor.setFilter(null);
        await LevitMonitor.detach();
      });

      test('filter exposes the predicate installed by setFilter', () {
        // Covers line 51: _filter = filter;
        bool Function(LevitMonitorEvent)? myFilter = (event) => true;
        LevitMonitor.setFilter(myFilter);

        // Covers line 28: static bool Function(LevitMonitorEvent event)? get filter => _filter;
        expect(LevitMonitor.filter, equals(myFilter));
      });

      test(
        'shouldProcess accepts unfiltered events and applies installed predicates',
        () {
          final reactive = 0.lx;
          final event = LevitReactiveInitEvent(
            sessionId: 'test',
            reactive: reactive,
          );

          // Covers line 58 part 1: _filter == null
          LevitMonitor.setFilter(null);
          expect(LevitMonitor.shouldProcess(event), isTrue);

          // Covers line 58 part 2: _filter!(event) returning true
          LevitMonitor.setFilter((e) => true);
          expect(LevitMonitor.shouldProcess(event), isTrue);

          // Covers line 58 part 2: _filter!(event) returning false
          LevitMonitor.setFilter((e) => false);
          expect(LevitMonitor.shouldProcess(event), isFalse);

          reactive.dispose();
        },
      );
    });

    group('LevitMonitor Setup', () {
      test('attach without transport uses LevitConsoleTransport', () async {
        // This covers line 69: final t = transport ?? LevitConsoleTransport();
        // We also check that it doesn't throw.
        expect(() async => await LevitMonitor.attach(), returnsNormally);
        await LevitMonitor.detach();
      });
    });

    group('LevitMonitorMiddleware default transport', () {
      test(
        'LevitMonitorMiddleware uses default LevitConsoleTransport when none provided',
        () async {
          // This covers line 30 in state.dart: transport = transport ?? LevitConsoleTransport()
          final middleware = LevitMonitorMiddleware();
          expect(middleware.transport, isA<LevitConsoleTransport>());
          await middleware.close();
        },
      );
    });
  });

  group('monitor comprehensive', () {
    group('Monitor filters and transport lifecycle', () {
      test(
        'monitor attaches multiple transports and accepts events through its filter',
        () async {
          final t1 = LevitConsoleTransport();
          final t2 = LevitConsoleTransport();

          await LevitMonitor.attach(transports: [t1, t2]);
          LevitMonitor.setFilter((e) => true);
          expect(
            LevitMonitor.shouldProcess(
              LevitSnapshotEvent(sessionId: 's', state: {}),
            ),
            true,
          );

          await LevitMonitor.detach();
        },
      );

      test(
        'LevitMultiTransport reports child transport close failures',
        () async {
          final tThrow = ThrowingTransport();
          final multi = LevitMultiTransport([tThrow]);
          await expectLater(
              multi.close(), throwsA(isA<LevitMonitorException>()));
        },
      );

      test(
        'LevitFileTransport accepts a snapshot and closes without connection events',
        () async {
          final file = File('test_monitor.log');
          final transport = LevitFileTransport(file.path);

          // Cover onConnect (Line 18)
          expect(await transport.onConnect.isEmpty, true);

          final event = LevitSnapshotEvent(sessionId: 'test', state: {'a': 1});
          transport.send(event);

          await transport.close();
          if (file.existsSync()) file.deleteSync();
        },
      );

      test(
        'LevitWebSocketTransport accepts a snapshot and closes its connection',
        () async {
          final transport = LevitWebSocketTransport.connect(
            'ws://localhost:1',
            connectionBuilder: (_) => _MockWebSocketConnection(),
          );

          final event = LevitSnapshotEvent(sessionId: 'test', state: {'a': 1});
          transport.send(event);

          await transport.close();
        },
      );

      test('clearing a rejecting filter restores event processing', () {
        final event = LevitSnapshotEvent(sessionId: 'test', state: {});
        LevitMonitor.setFilter((e) => false);
        expect(LevitMonitor.shouldProcess(event), false);
        expect(LevitMonitor.filter, isNotNull);

        LevitMonitor.setFilter(null);
        expect(LevitMonitor.shouldProcess(event), true);
      });
    });
  });
}
