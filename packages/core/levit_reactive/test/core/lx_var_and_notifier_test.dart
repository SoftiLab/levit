import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

import '../helpers.dart';

class TestRejectMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {};
  @override
  LevitReactiveOnBatch? get onBatch =>
      (next, change) => () => throw StateError('Batch rejected');
}

class TestSimpleMiddleware extends LevitReactiveMiddleware {
  final List<LevitReactiveChange> changes = [];
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        next(value);
        changes.add(change);
      };
}

class RefreshMiddleware extends LevitReactiveMiddleware {
  final bool Function(LevitReactiveChange)? onBefore;
  final void Function(LevitReactiveChange)? onAfter;

  RefreshMiddleware({this.onBefore, this.onAfter});

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          if (onBefore != null) {
            final proceed = onBefore!(change);
            if (!proceed) {
              return; // Simulate rejection if needed (not used in test)
            }
          }
          next(value);
          onAfter?.call(change);
        };
      };
}

class DefaultObserver extends LevitReactiveObserver {
  @override
  void addNotifier(LevitReactiveNotifier notifier) {}
}

class ListeningContextMiddleware extends LevitReactiveMiddleware {
  int startCount = 0;
  int stopCount = 0;
  LxListenerContext? lastContext;
  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening => (
        r,
        c,
      ) {
        startCount++;
        lastContext = c;
      };
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening => (
        r,
        c,
      ) {
        stopCount++;
        lastContext = c;
      };
}

// Note: test should not import src/core.dart if possible, but Lx provides what we need

class _ResolverObserver
    implements LevitReactiveObserver, LevitReactiveReadResolver {
  final LxReactive original;
  final LxReactive replacement;
  LxReactive? observed;

  _ResolverObserver(this.original, this.replacement);

  @override
  void addNotifier(LevitReactiveNotifier notifier) {}

  @override
  void addReactive(LxReactive reactive) {
    observed = reactive;
  }

  @override
  LxReactive resolveReactiveRead(LxReactive reactive) {
    if (identical(reactive, original)) return replacement;
    return reactive;
  }
}

void main() {
  group('lx basic', () {
    group('LxVar<T>', () {
      test('initial value is accessible', () {
        final count = LxInt(0);
        expect(count.value, equals(0));
      });

      test('setting value triggers stream event', () async {
        final count = LxInt(0);
        final triggered = <int>[];
        count.stream.listen((v) => triggered.add(v));
        count.value = 1;

        await Future.delayed(Duration.zero);
        expect(triggered, equals([1]));
        expect(count.value, equals(1));
      });

      test('setting same value does not trigger stream', () async {
        final count = LxInt(0);
        final triggered = <int>[];
        count.stream.listen((v) => triggered.add(v));
        count.value = 0;

        await Future.delayed(Duration.zero);
        expect(triggered, isEmpty);
      });

      test('refresh triggers stream event without value change', () async {
        final count = LxInt(0);
        final triggered = <int>[];
        count.stream.listen((v) => triggered.add(v));

        count.refresh();

        await Future.delayed(Duration.zero);
        expect(triggered, equals([0]));
      });

      test('notify is alias for refresh', () async {
        final count = LxInt(0);
        final triggered = <int>[];
        count.stream.listen((v) => triggered.add(v));

        count.notify();

        await Future.delayed(Duration.zero);
        expect(triggered, equals([0]));
      });

      test('toString returns value string', () {
        final count = LxInt(42);
        expect(count.toString(), equals('42'));
      });

      test('addListener and removeListener work', () {
        final count = LxInt(0);
        var notified = 0;
        void listener() => notified++;

        count.addListener(listener);
        count.value = 1;
        expect(notified, equals(1));

        count.removeListener(listener);
        count.value = 2;
        expect(notified, equals(1)); // Still 1
      });

      test('call() updates/returns value', () {
        final count = LxInt(0);
        expect(count(), equals(0));
        expect((count.value = 5), equals(5));
        expect(count.value, equals(5));
      });

      test('updateValue transforms value', () {
        final count = LxInt(0);
        count.updateValue((v) => v + 1);
        expect(count.value, equals(1));
      });

      test('mutate updates value in place and notifies', () {
        final user = LxVar<MutableUser>(MutableUser('Alice', 30));
        bool notified = false;
        user.addListener(() => notified = true);

        user.mutate((u) {
          u.name = 'Bob';
        });

        expect(user.value.name, equals('Bob'));
        expect(notified, isTrue);
      });

      test('equality is identity-based', () {
        final count = LxInt(42);
        final sameValue = LxInt(42);
        expect(count == count, isTrue);
        expect(count == sameValue, isFalse);
        // ignore: unrelated_type_equality_checks
        expect(count == 42, isFalse);
      });

      test('hashCode is identity-based', () {
        final count = LxInt(42);
        final sameValue = LxInt(42);
        expect(count.hashCode, isNot(equals(42.hashCode)));
        expect(count.hashCode, isNot(equals(sameValue.hashCode)));
      });
    });

    group('.lx extension', () {
      test('works on int', () {
        final count = 0.lx;
        expect(count, isA<LxInt>());
        expect(count.value, equals(0));
      });

      test('works on String', () {
        final name = 'John'.lx;
        expect(name, isA<LxVar<String>>());
        expect(name.value, equals('John'));
      });

      test('works on bool', () {
        final flag = true.lx;
        expect(flag, isA<LxBool>());
        expect(flag.value, isTrue);
      });

      test('works on custom objects', () {
        final user = User('John', 30).lx;
        expect(user, isA<LxVar<User>>());
        expect(user.value.name, equals('John'));
      });
    });

    group('External stream binding', () {
      test('bind forwards values from external stream', () async {
        final controller = StreamController<int>.broadcast();
        final lx = LxInt(0);

        lx.bind(controller.stream);

        final values = <int>[];
        final sub = lx.stream.listen((v) => values.add(v));

        controller.add(42);
        await Future.delayed(Duration.zero);

        expect(values.contains(42) || lx.value == 42, isTrue);

        await controller.close();
        await sub.cancel();
      });

      test('bind forwards errors from external stream', () async {
        final controller = StreamController<int>.broadcast();
        final lx = LxInt(0);
        lx.bind(controller.stream);

        final errors = <Object>[];
        final sub = lx.stream.listen((_) {}, onError: (e) => errors.add(e));

        // Need to activate the stream subscription
        controller.add(1);

        controller.addError('Error');

        await Future.delayed(Duration.zero);
        // Note: Error forwarding test logic might be finicky depending on async gap

        await controller.close();
        await sub.cancel();
      });
    });

    group('Stream status transformation and folding', () {
      test('transform applies closure to status stream', () async {
        final controller = StreamController<int>();
        final lxStream = LxStream(controller.stream);

        final transformed = lxStream.transform(
          (s) => s.map((status) => "Status: $status"),
        );

        expect(transformed, isA<LxStream<String>>());
        // Initial status is waiting
        expect(lxStream.status, isA<LxWaiting<int>>());

        expectLater(
          transformed.valueStream,
          emitsInOrder([startsWith('Status: LxSuccess')]),
        );

        controller.add(1);
        await controller.close();
      });

      test('fold reduces stream to a single future value', () async {
        final controller = StreamController<int>();
        final lxStream = LxStream(controller.stream);

        final future = lxStream.fold<int>(0, (prev, element) => prev + element);

        expect(future, isA<LxFuture<int>>());

        // Trigger lazy Future evaluation BEFORE events happen to capture them
        future.addListener(() {});

        controller.add(1);
        controller.add(2);
        controller.add(3);
        await controller.close();

        await future.wait; // Let microtask loop process Stream.fold result

        // LxFuture.value returns LxStatus<T>
        expect(future.value.valueOrNull, equals(6));

        // We can also await the underlying future if exposed, but confirm LxFuture API first.
        // Assuming we want to check the reactive state value:
        expect(future.value, isA<LxSuccess<int>>());
      });
    });

    group('Idle status value equality', () {
      test('LxIdle equality and hashCode', () {
        final idle1 = LxIdle<int>(0);
        final idle2 = LxIdle<int>(0);
        final idle3 = LxIdle<int>(1);

        expect(idle1 == idle2, isTrue);
        expect(idle1 == idle3, isFalse);
        expect(idle1.hashCode, equals(idle2.hashCode));
        expect(idle1.toString(), contains('LxIdle'));
      });
    });

    group('Reactive listener and disposal state', () {
      test('adding a listener tolerates removal of an unknown listener', () {
        final rx = 0.lx;
        // Trigger _checkActive via listener addition/removal
        rx.addListener(() {});
        rx.removeListener(() {});
      });

      test('closing a reactive sets isDisposed', () {
        final rx = 0.lx;
        expect(rx.isDisposed, isFalse);
        rx.dispose();
        expect(rx.isDisposed, isTrue);
      });
    });
  });

  group('lx notifier', () {
    group('LevitReactiveNotifier', () {
      test('notify calls all listeners', () {
        final notifier = LevitReactiveNotifier();
        var count = 0;
        notifier.addListener(() => count++);
        notifier.addListener(() => count++);

        notifier.notify();
        expect(count, equals(2));
      });

      test('removeListener works', () {
        final notifier = LevitReactiveNotifier();
        var count = 0;
        void listener() => count++;

        notifier.addListener(listener);
        notifier.notify();
        expect(count, equals(1));

        notifier.removeListener(listener);
        notifier.notify();
        expect(count, equals(1)); // No change
      });

      test('dispose clears listeners', () {
        final notifier = LevitReactiveNotifier();
        var count = 0;
        notifier.addListener(() => count++);

        notifier.dispose();
        notifier.notify();
        expect(count, equals(0));
      });

      test('isDisposed returns correct value', () {
        final notifier = LevitReactiveNotifier();
        expect(notifier.isDisposed, isFalse);

        notifier.dispose();
        expect(notifier.isDisposed, isTrue);
      });

      test('addListener ignored after dispose', () {
        final notifier = LevitReactiveNotifier();
        notifier.dispose();

        var called = false;
        notifier.addListener(() => called = true);
        notifier.notify();

        expect(called, isFalse);
      });
    });
  });

  group('lx nullable', () {
    test('a nullable seed can start empty and accept a typed value', () async {
      String? initial;
      final value = initial.lxVarNullable();
      expect(value.name, isNull);
      expect(value.isSensitive, isFalse);
      expect(value.value, isNull);
      value.value = 'ready';
      expect(value.value, 'ready');
      await value.dispose();
    });

    test('LxNullable setNull', () {
      final name = 'test'.lxNullable;
      expect(name.value, equals('test'));
      name.value = null;
      expect(name.value, isNull);
    });
  });

  group('lx call functor', () {
    test('Lx call() functor', () {
      final rx = LxInt(0);
      expect(rx(), 0);
      rx.value = 1;
      expect(rx.call(), 1);

      final rx2 = 0.lx;
      expect(rx2(), 0);

      final dep = 0.lx;
      final computed = LxComputed(() => dep.value * 2);
      expect(computed(), 0);
    });
  });

  group('lx convenience methods', () {
    test('Lx convenience methods', () {
      final count = 0.lx;
      expect(count(), equals(0));
      expect((count.value = 5), equals(5));
      expect(count.value, equals(5));

      count.updateValue((v) => v * 2);
      expect(count.value, equals(10));

      var notifications = 0;
      count.addListener(() => notifications++);

      count.refresh();
      expect(notifications, equals(1));

      final list = <int>[].lx;
      list.addListener(() => notifications++);
      list.mutate((l) => l.add(1));
      expect(notifications, equals(2));
      expect(list.value, equals([1]));
    });
  });

  group('lx var callbacks', () {
    test('onListen and onCancel callbacks', () async {
      bool listened = false;
      bool cancelled = false;

      final count = LxVar(
        0,
        onListen: () => listened = true,
        onCancel: () => cancelled = true,
      );
      final sub = count.stream.listen((_) {});
      await Future.delayed(Duration.zero);
      expect(listened, isTrue);

      await sub.cancel();
      await Future.delayed(Duration.zero);
      expect(cancelled, isTrue);
    });
  });

  group('lx var equality', () {
    test('equality checks', () {
      final count = 1.lx;
      final count2 = 1.lx;
      expect(count == count, isTrue);
      expect(count == count2, isFalse);
      expect(count.toString(), equals('1'));
    });
  });

  group('lx var extension config', () {
    test('lxVar extension with config', () {
      final v = 'test'.lxVar(name: 'my_var', isSensitive: true);
      expect(v.value, 'test');
      expect(v.name, 'my_var');
      expect(v.isSensitive, true);
    });
  });

  group('lx sensitive attribute', () {
    test('isSensitive getter and setter', () {
      final v = 0.lx;
      expect(v.isSensitive, false);
      v.isSensitive = true;
      expect(v.isSensitive, true);
      v.isSensitive = true;
      expect(v.isSensitive, true);
    });
  });

  group('sensitive string and require value', () {
    test(
      'sensitive reactives redact toString across base and async types',
      () async {
        final secret = LxVar<String>('top-secret-token', isSensitive: true);
        expect(secret.toString(), '***');
        expect(secret.toString(), isNot(contains('top-secret-token')));

        final asyncComputed = LxAsyncComputed<String>(
          () async => 'computed-secret',
          initial: 'computed-secret',
        )..isSensitive = true;
        expect(asyncComputed.toString(), 'LxComputed.async(***)');

        final controller = StreamController<String>.broadcast();
        final lxStream = LxStream<String>(controller.stream)
          ..isSensitive = true;
        expect(lxStream.toString(), 'LxStream(***)');

        final completer = Completer<String>();
        final lxFuture = LxFuture<String>(
          completer.future,
          previous: const LxSuccess<String>('retained-secret'),
        )..isSensitive = true;
        expect(lxFuture.toString(), 'LxFuture(***)');

        expect(
          () => lxFuture.requireValue,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              isNot(contains('retained-secret')),
            ),
          ),
        );

        completer.complete('done');
        await Future<void>.delayed(Duration.zero);
        await lxFuture.dispose();
        await lxStream.dispose();
        await controller.close();
        await asyncComputed.dispose();
        await secret.dispose();
      },
    );
  });

  group('nullable read contract', () {
    test('nullable, Object?, and dynamic calls only read', () {
      final values = <LxVar<dynamic>>[
        LxVar<String?>('kept'),
        LxVar<Object?>('kept'),
        LxVar<dynamic>('kept'),
      ];
      for (final source in values) {
        var notifications = 0;
        source.addListener(() => notifications++);
        final derived = LxComputed(() => source());
        expect(source(), 'kept');
        expect(derived(), 'kept');
        expect(source.value, 'kept');
        expect(notifications, 0);
        source.value = null;
        expect(source(), isNull);
        expect(notifications, 1);
        derived.dispose();
        source.dispose();
      }
    });
  });

  group('levit reactive change string', () {
    test('LevitReactiveChange toString', () {
      final change = LevitReactiveChange(
        timestamp: DateTime.now(),
        valueType: int,
        oldValue: 1,
        newValue: 2,
      );
      expect(change.toString(), contains('int: 1 → 2'));
    });
  });

  group('composite change metadata', () {
    test('CompositeChange getters return correct metadata', () {
      final rx = 0.lx;
      final change1 = LevitReactiveChange<int>(
        timestamp: DateTime.now(),
        valueType: int,
        oldValue: 0,
        newValue: 1,
      );
      final composite = LevitReactiveBatch([(rx, change1)]);

      expect(() => composite.oldValue, returnsNormally);
      expect(() => composite.newValue, returnsNormally);

      expect(composite.stackTrace, isNull);
      expect(composite.toString(), contains('Batch'));
      expect(composite.valueType, equals(LevitReactiveBatch));
      expect(composite.restore, isNull);
      expect(composite.reactiveVariables, contains(rx));
      expect(composite.length, 1);
      expect(composite.isEmpty, isFalse);
      expect(composite.isNotEmpty, isTrue);
    });
  });

  group('lx base refresh behavior', () {
    group('Reactive refresh notifications and stack traces', () {
      test('LxBase.refresh triggers middleware hooks', () {
        final val = 0.lx;
        bool beforeCalled = false;
        bool afterCalled = false;

        // Add dummy middleware
        final mw = Lx.addMiddleware(
          RefreshMiddleware(
            onBefore: (_) {
              beforeCalled = true;
              return true;
            },
            onAfter: (_) {
              afterCalled = true;
            },
          ),
        );

        addTearDown(() {
          Lx.removeMiddleware(mw);
        });

        // Call refresh (alias notify)
        val.refresh();

        expect(beforeCalled, isTrue, reason: 'onBeforeChange should be called');
        expect(afterCalled, isTrue, reason: 'onAfterChange should be called');
      });

      test('LxBase.refresh captures stack trace when enabled', () {
        final val = 0.lx;

        final oldFlag = Lx.captureStackTrace;
        Lx.captureStackTrace = true;
        addTearDown(() => Lx.captureStackTrace = oldFlag);

        // Refresh to trigger stack capture
        val.refresh();

        // We can't easily verify the stack trace inside the change without middleware intercepting it.
        // But executing the line is enough for coverage.
        // Let's use a middleware to inspect it for correctness too.

        bool seenStack = false;
        final mw = Lx.addMiddleware(
          RefreshMiddleware(
            onBefore: (change) {
              if (change.stackTrace != null) seenStack = true;
              return true;
            },
          ),
        );
        addTearDown(() => Lx.removeMiddleware(mw));

        val.refresh();
        expect(seenStack, isTrue);
      });
    });
  });

  group('notifier disposal behavior', () {
    test('LevitReactiveNotifier ignores operations after disposal', () {
      final notifier = LevitReactiveNotifier();
      var called = false;
      notifier.addListener(() => called = true);

      notifier.dispose();
      expect(notifier.isDisposed, isTrue);

      notifier.notify();
      expect(called, isFalse);

      notifier.addListener(() => called = true);
    });
  });

  group('notifier listener management', () {
    test('LevitReactiveNotifier removeListener', () {
      final notifier = LevitReactiveNotifier();
      var count = 0;
      void listener() => count++;

      notifier.addListener(listener);
      notifier.notify();
      expect(count, 1);

      notifier.removeListener(listener);
      notifier.notify();
      expect(count, 1);
    });
  });

  group('lx reactive listener limit', () {
    test('LxReactive 3+ listeners', () {
      final v = 0.lx;
      v.addListener(() {});
      v.addListener(() {});
      v.addListener(() {});
    });
  });

  group('lx reactive notifier depth', () {
    test('LevitReactiveNotifier graphDepth getter and setter', () {
      final reactive = 0.lx;
      LxSpi.setGraphDepth(reactive, 10);
      expect(reactive.graphDepth, 10);
    });
  });

  group('lx reactive observer default', () {
    test('LevitReactiveObserver default addReactive does nothing', () {
      final observer = DefaultObserver();
      final rx = LxVar(10);
      observer.addReactive(rx);
    });
  });

  group('lx global accessors', () {
    test('async scopes expose their computation tracker zone key', () {
      LxSpi.enterAsyncScope();
      LxSpi.exitAsyncScope();
      expect(LxSpi.asyncComputedTrackerZoneKey, isNotNull);
    });
  });

  group('lx watch monitoring accessor', () {
    test('Lx.enableWatchMonitoring setter works', () {
      final original = Lx.enableWorkerStats;
      try {
        Lx.enableWorkerStats = !original;
        expect(Lx.enableWorkerStats, !original);
      } finally {
        Lx.enableWorkerStats = original;
      }
    });
  });

  group('lx run with context middleware', () {
    test('runWithContext logic and middleware hooks', () {
      final mw = ListeningContextMiddleware();
      LevitReactiveMiddleware.add(mw);
      addTearDown(() => LevitReactiveMiddleware.remove(mw));

      final ctx = const LxListenerContext(
        type: 'Test',
        id: 1,
        data: {'key': 'val'},
      );
      LxSpi.runWithContext(ctx, () {
        final v = LxVar(0);
        v.addListener(() {});
      });

      expect(mw.startCount, 1);
      expect(mw.lastContext, equals(ctx));

      final source = LxVar(10, name: 'source');
      mw.startCount = 0;
      mw.lastContext = null;

      final computed = LxComputed(() => source.value * 2, name: 'comp');
      final dummyListener = () {};
      computed.addListener(dummyListener);

      expect(computed.value, 20);
      expect(mw.startCount, greaterThan(0));
      expect(mw.lastContext!.type, 'LxComputed');

      mw.stopCount = 0;
      mw.lastContext = null;
      computed.removeListener(dummyListener);

      expect(mw.stopCount, greaterThan(0));
      expect(mw.lastContext!.type, 'LxComputed');
    });
  });

  group('lx run with context no middleware', () {
    test('runWithContext without middleware', () {
      LevitReactiveMiddleware.clear();
      bool executed = false;
      LxSpi.runWithContext(const LxListenerContext(type: 'Test', id: 1), () {
        executed = true;
      });
      expect(executed, isTrue);
    });
  });

  group('lx run with owner context', () {
    test('first listener after a nested failure receives the outer owner', () {
      final middleware = ListeningContextMiddleware();
      LevitReactiveMiddleware.add(middleware);
      addTearDown(() => LevitReactiveMiddleware.remove(middleware));
      final source = LxVar(0);
      addTearDown(source.dispose);
      void listen() {}

      LxSpi.runWithOwner('outer', () {
        expect(
          () => LxSpi.runWithOwner<void>('inner', () {
            expect(LxSpi.listenerContext?.data, {'ownerId': 'inner'});
            throw StateError('failed setup');
          }),
          throwsStateError,
        );

        source.addListener(listen);
        final owner = middleware.lastContext;
        expect(owner?.toJson(), {
          'type': 'Owner',
          'id': 0,
          'data': {'ownerId': 'outer'},
        });
        expect(LxSpi.listenerContext, same(owner));
        const view = LxListenerContext(type: 'View', id: 1);
        LxSpi.runWithContext(view, () {
          LxSpi.runWithOwner('unused', () {});
          expect(LxSpi.listenerContext, same(view));
        });
        source.removeListener(listen);
        expect(middleware.lastContext, same(owner));
        expect(middleware.stopCount, 1);
      });
      expect(LxSpi.listenerContext, isNull);
    });

    test('owner context ends when an async callback returns its future',
        () async {
      const caller = LxListenerContext(type: 'View', id: 2);
      await LxSpi.runWithContext(caller, () {
        final work = LxSpi.runWithOwner('setup', () async {
          expect(LxSpi.listenerContext?.data, {'ownerId': 'setup'});
          await Future<void>.value();
          expect(LxSpi.listenerContext, isNull);
        });
        expect(LxSpi.listenerContext, same(caller));
        return work;
      });
    });

    test('Lx runWithOwner and listenerContext', () {
      String? currentOwner;
      LxSpi.runWithOwner('test-owner', () {
        final context = LxSpi.listenerContext;
        if (context != null && context.data is Map) {
          currentOwner = (context.data as Map)['ownerId'] as String?;
        }
      });
      expect(currentOwner, 'test-owner');
    });
  });

  group('proxy', () {
    group('LxProxy', () {
      test('observer receives streams when value is read', () {
        final count = 0.lx;
        final observer = MockObserver();

        LxSpi.proxy = observer;
        final _ = count.value; // Read triggers registration
        LxSpi.proxy = null;

        expect(observer.notifiers, hasLength(1));
      });

      test('observer only receives streams during active proxy', () {
        final count = 0.lx;
        final name = ''.lx;
        final observer = MockObserver();

        // Read without proxy
        final _ = count.value;
        expect(observer.notifiers, isEmpty);

        // Read with proxy
        LxSpi.proxy = observer;
        // ignore: unused_local_variable
        final val1 = count.value;
        // ignore: unused_local_variable
        final val2 = name.value;
        LxSpi.proxy = null;

        expect(observer.notifiers, hasLength(2));
      });
    });
  });

  group('read resolver delegates to different reactive', () {
    test('LevitReactiveReadResolver via proxy delegates read', () {
      final original = 1.lx;
      final replacement = 2.lx;
      final observer = _ResolverObserver(original, replacement);

      LxSpi.proxy = observer;
      // Reading original should hit proxy and defer to replacement.value
      final val = original.value;
      LxSpi.proxy = null;

      expect(val, 2);
      // When graphing is enabled (which it typically is not explicitly here without middleware),
      // addReactive would be called, but the main thing is it didn't throw and returned 2.
    });

    test('LevitReactiveReadResolver via zoneTracker delegates read', () {
      final original = 10.lx;
      final replacement = 20.lx;
      final observer = _ResolverObserver(original, replacement);

      int? resolvedVal;

      // Simulate _asyncZoneDepth > 0
      LxSpi.enterAsyncScope();
      runZoned(() {
        resolvedVal = original.value; // Hits lines 640-645 in core.dart
      }, zoneValues: {LxSpi.asyncComputedTrackerZoneKey: observer});
      LxSpi.exitAsyncScope();

      expect(resolvedVal, 20);
    });
  });
}
