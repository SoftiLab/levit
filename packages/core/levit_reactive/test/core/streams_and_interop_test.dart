import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:rxdart/rxdart.dart';
import 'package:test/test.dart';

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

class GapTestObserver extends LevitReactiveMiddleware {
  int initCount = 0;
  @override
  void Function(LxReactive)? get onInit => (r) => initCount++;
}

// Simple built-in debounce transformer helper
StreamTransformer<T, T> _debounceBuiltIn<T>(Duration d) {
  Timer? timer;
  return StreamTransformer<T, T>((Stream<T> input, bool cancelOnError) {
    late StreamController<T> controller;
    StreamSubscription<T>? subscription;

    controller = StreamController<T>(
      onListen: () {
        subscription = input.listen(
          (data) {
            timer?.cancel();
            timer = Timer(d, () => controller.add(data));
          },
          onError: controller.addError,
          onDone: () {
            timer?.cancel();
            controller.close();
          },
          cancelOnError: cancelOnError,
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        timer?.cancel();
        return subscription?.cancel();
      },
      sync: true,
    );
    return controller.stream.listen(null);
  });
}

void main() {
  group('lx bind errors', () {
    test('bind handles errors', () async {
      final controller = StreamController<int>();
      final count = 0.lx;
      count.bind(controller.stream);

      final future = expectLater(count.stream, emitsError('Stream Error'));
      controller.addError('Stream Error');

      await future;
      await controller.close();
    });
  });

  group('lx bind stream errors', () {
    test('Lx bind handles stream errors', () async {
      final controller = StreamController<int>();
      final count = 0.lx;
      count.bind(controller.stream);

      final events = <dynamic>[];
      final sub = count.stream.listen(
        (v) => events.add(v),
        onError: (e) => events.add('Error: $e'),
      );

      controller.addError('Stream Error');
      controller.add(5);

      await Future.delayed(Duration.zero);
      await Future.delayed(Duration(milliseconds: 10));

      expect(events, contains(5));
      expect(count.value, equals(5));

      await sub.cancel();
      await controller.close();
    });
  });

  group('lx future extension', () {
    test('Future.lx extension creates LxFuture', () async {
      final future = Future.value(42);
      final lxFuture = future.lx;

      expect(lxFuture, isA<LxFuture<int>>());

      await Future.delayed(Duration(milliseconds: 10));
      expect(lxFuture.status, isA<LxSuccess<int>>());
      expect(lxFuture.valueOrNull, equals(42));
    });
  });

  group('lx stream init observer', () {
    test('LxStream constructor calls observer.onInit', () {
      final obs = GapTestObserver();
      Lx.addMiddleware(obs);
      addTearDown(() => Lx.removeMiddleware(obs));

      LxStream<int>.idle();
      expect(obs.initCount, 1);
    });
  });

  group('reactive bind stream', () {
    group('Reactive binding to external streams', () {
      test('bind early returns if the same stream is bound again', () async {
        final v = 0.lx;
        final controller = StreamController<int>.broadcast();
        final stream = controller.stream;

        v.bind(stream);
        // Bind exact same stream again to hit line 912
        v.bind(stream);

        // Verify the stream is still bound properly
        expect(v.hasListener, isFalse);

        final events = <int>[];
        final sub = v.stream.listen(events.add);

        controller.add(42);
        await Future.delayed(Duration.zero);

        expect(events, contains(42));
        await sub.cancel();
        await controller.close();
      });

      test('exercises _hasStreamListener logic natively', () {
        final v = 0.lx;
        final controller = StreamController<int>.broadcast();

        // Bind stream
        v.bind(controller.stream);

        // Create a computed that relies on v. This naturally invokes stream listeners locally.
        final comp = LxComputed(() => v.value * 2);

        final compEvents = <int>[];
        final compSub = comp.stream.listen(compEvents.add);

        // Listen to v's stream directly to increment externalListeners
        final vEvents = <int>[];
        final vSub = v.stream.listen(vEvents.add);

        controller.add(10);

        expect(v.hasListener, isTrue); // Should be true

        vSub.cancel();
        compSub.cancel();
        controller.close();
      });
    });
  });

  group('closed stream access', () {
    test(
        'reading stream after close returns closed stream and never fires onListen',
        () async {
      var listenCount = 0;
      final value = LxVar<int>(0, onListen: () => listenCount++);
      await value.dispose();

      var done = false;
      final sub = value.stream.listen((_) {}, onDone: () => done = true);
      await Future<void>.delayed(Duration.zero);

      expect(done, isTrue);
      expect(listenCount, 0);
      await sub.cancel();
    });

    test(
        'asReadable.wait on closed LxAsyncComputed fails promptly with StateError',
        () async {
      final computed = LxComputed.async(() async => 1);
      await computed.dispose();

      await expectLater(
        computed.asReadable.wait.timeout(const Duration(seconds: 1)),
        throwsStateError,
      );
    });
  });

  group('derived stream sensitivity', () {
    for (final sensitive in [true, false]) {
      test(
          'derived streams and reductions inherit source sensitivity of $sensitive',
          () async {
        final source = LxStream(Stream.value(7), isSensitive: sensitive);
        final value = LxVar(7, isSensitive: sensitive);
        final computed = LxComputed(() => value.value, isSensitive: sensitive);
        final reduced = source.reduce((a, b) => a + b);
        final folded = source.fold(0, (a, b) => a + b);
        final outputs = <LxReactive>[
          source.map((v) => v),
          source.asyncMap((v) async => v),
          source.expand((v) => [v]),
          source.where((_) => true),
          source.distinct(),
          source.transform((stream) => stream),
          value.transform((stream) => stream),
          computed.transform((stream) => stream),
          reduced,
          folded,
          reduced.asLxStream,
        ];
        expect(await reduced.wait, 7);
        expect(await folded.wait, 7);
        for (final output in outputs.reversed) {
          expect(output.isSensitive, sensitive);
          await output.dispose();
        }
        await computed.dispose();
        await value.dispose();
        await source.dispose();
      });
    }
  });

  group('stream transform', () {
    group('LxStream Transformations', () {
      test('map transforms values', () async {
        final controller = StreamController<int>();
        final stream = LxStream(controller.stream);

        final doubled = stream.map((x) => x * 2);
        doubled.addListener(() {}); // Activate stream

        expect(doubled.status, isA<LxWaiting>());

        controller.add(10);
        await Future.delayed(Duration.zero);

        expect(doubled.value.valueOrNull, 20);
        expect(doubled.status, isA<LxSuccess<int>>());

        controller.close();
      });

      test('where filters values', () async {
        final controller = StreamController<int>();
        final stream = LxStream(controller.stream);

        final even = stream.where((x) => x.isEven);
        even.addListener(() {}); // Activate stream

        controller.add(1);
        await Future.delayed(Duration.zero);
        expect(even.status, isA<LxWaiting>()); // Should not update

        controller.add(2);
        await Future.delayed(Duration.zero);
        expect(even.value.valueOrNull, 2);

        controller.close();
      });

      test('asyncMap handles async transformations', () async {
        final controller = StreamController<int>();
        final stream = LxStream(controller.stream);

        final stringified = stream.asyncMap((x) async {
          await Future.delayed(const Duration(milliseconds: 10));
          return 'Value: $x';
        });
        stringified.addListener(() {}); // Activate stream

        controller.add(5);
        await Future.delayed(Duration.zero);
        expect(stringified.status, isA<LxWaiting>());

        await Future.delayed(const Duration(milliseconds: 20));
        expect(stringified.value.valueOrNull, 'Value: 5');

        controller.close();
      });

      test('distinct filters duplicates', () async {
        final controller = StreamController<int>();
        final stream = LxStream(controller.stream);

        var updateCount = 0;
        final distinct = stream.distinct();
        distinct.addListener(() {
          if (distinct.isSuccess) updateCount++;
        });
        // Listener already added above, so stream is active!

        controller.add(1);
        await Future.delayed(Duration.zero);
        expect(updateCount, 1);

        controller.add(1); // Duplicate
        await Future.delayed(Duration.zero);
        expect(updateCount, 1); // Should not increment

        controller.add(2);
        await Future.delayed(Duration.zero);
        expect(updateCount, 2);

        controller.close();
      });

      test('expand flats iterables', () async {
        final controller = StreamController<List<int>>();
        final stream = LxStream(controller.stream);

        final flattened = stream.expand((list) => list);

        final values = <int>[];
        flattened.addListener(() {
          if (flattened.status case LxSuccess<int>(:final value)) {
            values.add(value);
          }
        });
        // Listener added above.

        controller.add([1, 2, 3]);
        await Future.delayed(Duration.zero);

        // Note: LxStream usually holds ONE current value.
        // expand emits multiple events. LxStream will update its value 3 times rapidly.
        expect(values, [1, 2, 3]);
        expect(flattened.value.valueOrNull, 3); // Last value

        controller.close();
      });

      test('reduce accumulates to Future', () async {
        final controller = StreamController<int>();
        final stream = LxStream(controller.stream);

        final sumFuture = stream.reduce((a, b) => a + b);

        controller.add(1);
        controller.add(2);
        controller.add(3);
        controller.close();

        final result = await sumFuture.wait;
        expect(result, 6);
      });

      test('LxFuture converts to LxStream', () async {
        final future = LxFuture(
          Future.delayed(const Duration(milliseconds: 10), () => 42),
        );
        final stream = future.asLxStream;
        stream.addListener(() {}); // Activate

        expect(stream.status, isA<LxWaiting>());

        await Future.delayed(const Duration(milliseconds: 20));
        expect(stream.value.valueOrNull, 42);
        expect(stream.status, isA<LxSuccess<int>>());
      });
    });
  });

  group('rxdart interop', () {
    group('RxDart Interop', () {
      test('works with built-in transformer', () async {
        final query = ''.lx;
        final values = <String>[];

        // Using a local StreamTransformer (built-in style)
        LxWorker(
          query.transform(
            (stream) =>
                stream.transform(_debounceBuiltIn(Duration(milliseconds: 50))),
          ),
          (status) {
            if (status is LxSuccess<String>) {
              values.add(status.value);
            }
          },
        );

        query.value = 'a';
        query.value = 'ab';
        query.value = 'abc';

        await Future.delayed(Duration(milliseconds: 100));
        expect(values, equals(['abc']));
      });

      test('works with RxDart transformer', () async {
        final query = ''.lx;
        final values = <String>[];

        // Using RxDart's DebounceStreamTransformer
        // Note: LxReactive.transform(transformer) expects StreamTransformer<T, R>
        LxWorker(
          query.transform((s) => s.debounceTime(Duration(milliseconds: 50))),
          (status) {
            if (status is LxSuccess<String>) {
              values.add(status.value);
            }
          },
        );

        query.value = 'a';
        query.value = 'ab';
        query.value = 'abc';

        await Future.delayed(Duration(milliseconds: 100));
        expect(values, equals(['abc']));
      });

      test('works with RxDart via extension-style (conversion)', () async {
        final query = ''.lx;
        final values = <String>[];

        // We can also just transform the value stream directly if we want
        // and wrap it back into an LxStream.
        final rxStream =
            query.stream.debounceTime(Duration(milliseconds: 50)).lx;

        LxWorker(rxStream, (status) {
          if (status is LxSuccess<String>) {
            values.add(status.value);
          }
        });

        query.value = 'a';
        query.value = 'ab';
        query.value = 'abc';

        await Future.delayed(Duration(milliseconds: 100));
        expect(values, equals(['abc']));
      });
    });
  });

  group('select', () {
    group('LxBase.select', () {
      test(
        'should return a computed that updates when selected value changes',
        () {
          final state = {'count': 0, 'data': 'initial'}.lx;

          // Select only the 'count' property
          final countSelect = state.select((val) => val['count']);

          expect(countSelect.value, 0);

          // Verify updates
          state.value = {'count': 1, 'data': 'initial'};
          expect(countSelect.value, 1);

          state.value = {'count': 2, 'data': 'changed'};
          expect(countSelect.value, 2);
        },
      );

      test(
        'should not notify when source changes but selected value remains same',
        () {
          final state = {'count': 0, 'data': 'initial'}.lx;

          // Select only the 'count' property
          final countSelect = state.select((val) => val['count']);

          int notifications = 0;
          countSelect.addListener(() {
            notifications++;
          });

          expect(countSelect.value, 0);
          expect(notifications, 0);

          // Update 'data' but keep 'count' same
          state.value = {'count': 0, 'data': 'changed'};

          // Should NOT notify because count is still 0
          expect(notifications, 0);
          expect(countSelect.value, 0);

          // Update 'count'
          state.value = {'count': 1, 'data': 'changed'};

          // Should notify now
          expect(notifications, 1);
          expect(countSelect.value, 1);
        },
      );

      test('should support nested objects', () {
        final user = {
          'profile': {'name': 'John', 'age': 30},
        }.lx;

        final nameSelect = user.select((val) => val['profile']!['name']);

        expect(nameSelect.value, 'John');

        // Update age, verify name doesn't trigger
        int nameNotifications = 0;
        nameSelect.addListener(() => nameNotifications++);

        user.value = {
          'profile': {'name': 'John', 'age': 31},
        };
        expect(nameNotifications, 0);
        expect(nameSelect.value, 'John');

        // Update name
        user.value = {
          'profile': {'name': 'Jane', 'age': 31},
        };
        expect(nameNotifications, 1);
        expect(nameSelect.value, 'Jane');
      });
    });
  });

  group('wait', () {
    group('LxFuture.wait', () {
      test('returns active future when running', () async {
        final completer = Completer<int>();
        final lx = LxFuture(completer.future);

        final future = lx.wait;
        completer.complete(42);

        expect(await future, 42);
      });

      test('returns active future if running (even with initial)', () async {
        final lx = LxFuture(Future.value(42), initial: 10);
        expect(await lx.wait, 42); // Waits for the active future
      });

      test('returns immediate future if already successful (idle)', () async {
        final lx = LxFuture<int>.idle(initial: 10);
        expect(await lx.wait, 10);
      });

      test('throws if idle and no value', () {
        final lx = LxFuture<int>.idle();
        expect(() => lx.wait, throwsStateError);
      });
    });

    group('LxStream.wait', () {
      test('waits for next value if pending', () async {
        final controller = StreamController<int>();
        addTearDown(() => unawaited(controller.close()));
        final lx = LxStream(controller.stream);

        final future = lx.wait;
        controller.add(42);

        expect(await future, 42);
      });

      test('returns immediate future if already successful', () async {
        final controller = StreamController<int>();
        addTearDown(() => unawaited(controller.close()));
        final lx = LxStream(controller.stream, initial: 10);

        expect(await lx.wait, 10);
      });
    });
  });

  group('wait error', () {
    test('LxStream.wait throws on error', () async {
      final controller = StreamController<int>();
      addTearDown(() => unawaited(controller.close()));
      final lx = LxStream(controller.stream);

      final future = lx.wait;

      // Emit error
      controller.addError('fail');

      // Future should verify that 'wait' completes with error
      await expectLater(future, throwsA('fail'));
    });

    test('LxStream.wait throws immediate error', () async {
      // Initial error state
      // We can simulate this by having a stream that already emitted error
      // But constructor takes stream.
      // LxStream doesn't support "initial error" in constructor easily without 'idle'.

      // Let's manually set it via private access if possible? No.
      // Use controller.
      final controller = StreamController<int>();
      addTearDown(() => unawaited(controller.close()));
      final lx = LxStream(controller.stream);
      controller.addError('fail');
      await Future.delayed(Duration.zero); // Process error

      // expect(lx.isError, isTrue); // Fails because stream is lazy and inactive

      // Now wait
      await expectLater(lx.wait, throwsA('fail'));
    });
  });
}
