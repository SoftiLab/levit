import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

// Helper transformers for tests
StreamTransformer<T, T> _takeFirst<T>() =>
    StreamTransformer<T, T>.fromBind((s) => s.take(1));
StreamTransformer<T, T> _skip<T>(int n) =>
    StreamTransformer<T, T>.fromBind((s) => s.skip(n));
StreamTransformer<T, T> _distinct<T>() =>
    StreamTransformer<T, T>.fromBind((s) => s.distinct());

// Wait, I should probably just use better StreamTransformer implementations.
// I'll implement them properly below.

StreamTransformer<T, T> _debounce<T>(Duration d) {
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
    );
    return controller.stream.listen(null);
  });
}

StreamTransformer<T, T> _throttle<T>(Duration d) {
  bool canFire = true;
  return StreamTransformer<T, T>((Stream<T> input, bool cancelOnError) {
    late StreamController<T> controller;
    StreamSubscription<T>? subscription;

    controller = StreamController<T>(
      onListen: () {
        subscription = input.listen(
          (data) {
            if (canFire) {
              canFire = false;
              controller.add(data);
              Timer(d, () => canFire = true);
            }
          },
          onError: controller.addError,
          onDone: controller.close,
          cancelOnError: cancelOnError,
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream.listen(null);
  });
}

class _ErrorReactive<T> implements LxReactive<T> {
  final _controller = StreamController<T>.broadcast();
  T _value;

  _ErrorReactive(this._value);

  @override
  T get value => _value;
  set value(T v) {
    _value = v;
    _controller.add(v);
  }

  @override
  Stream<T> get stream => _controller.stream;

  @override
  void addListener(void Function() l) {}

  @override
  void removeListener(void Function() l) {}

  @override
  Future<void> dispose() => _controller.close();

  @override
  void refresh() => _controller.add(_value);

  void addError(Object e) => _controller.addError(e, StackTrace.current);

  @override
  String? name;

  @override
  String? ownerId;

  @override
  final int id = 0;

  @override
  bool isSensitive = false;
}

/// Runs [body] and returns the errors it reported to its zone.
List<Object> _zoneErrors(void Function() body) {
  final errors = <Object>[];
  runZonedGuarded(body, (error, _) => errors.add(error));
  return errors;
}

final class _ListenerAndGraphObserver extends LevitReactiveMiddleware {
  int adds = 0;
  int removes = 0;
  final List<List<LxReactive>> graphs = [];

  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening =>
      (_, __) => adds++;

  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening =>
      (_, __) => removes++;

  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange =>
      (_, deps) => graphs.add(List<LxReactive>.from(deps));
}

/// Runs [body] and returns the errors that reached its zone.
Future<List<Object>> uncaughtBy(Future<void> Function() body) async {
  final errors = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() async {
    await body();
    await Future<void>.delayed(Duration.zero);
    done.complete();
  }, (error, _) => errors.add(error));
  await done.future;
  return errors;
}

class _SetCountingMiddleware extends LevitReactiveMiddleware {
  int setCount = 0;

  @override
  LevitReactiveOnSet get onSet => (next, reactive, change) {
        return (value) {
          setCount++;
          next(value);
        };
      };
}

void main() {
  test('direct listeners read fresh unobserved values across nested writes',
      () async {
    final source = 0.lx;
    final doubled = LxComputed(() => source.value * 2);
    final reads = <int>[];
    expect(doubled.value, 0);
    source.addListener(() {
      reads.add(doubled.value);
      if (source.value == 1) source.value = 2;
    });

    source.value = 1;
    source.value = 2;
    Lx.batch(() {
      source.value = 3;
      expect(doubled.value, 6);
      source.value = 4;
    });
    expect(reads, [2, 4, 8]);
    await doubled.dispose();
    await source.dispose();
  });

  group('watch', () {
    group('watch function', () {
      test('watch fires on every change', () async {
        final count = 0.lx;
        final values = <int>[];
        LxWorker(count, (v) => values.add(v));

        count.value = 1;
        count.value = 2;
        count.value = 3;

        await Future.delayed(Duration.zero);
        expect(values, equals([1, 2, 3]));
      });

      test('watch with takeFirst fires only on first change', () async {
        final count = 0.lx;
        final values = <int>[];
        LxWorker(count.transform((s) => s.transform(_takeFirst())), (v) {
          if (v is LxSuccess<int>) values.add(v.value);
        });

        count.value = 1;
        count.value = 2;
        count.value = 3;

        await Future.delayed(Duration.zero);
        expect(values, equals([1]));
      });

      test('debounce transform waits for value to settle', () async {
        final query = ''.lx;
        final values = <String>[];
        LxWorker(
          query.transform(
            (s) => s.transform(_debounce(Duration(milliseconds: 50))),
          ),
          (v) {
            if (v is LxSuccess<String>) values.add(v.value);
          },
        );

        query.value = 'a';
        query.value = 'ab';
        query.value = 'abc';

        // Before debounce duration
        await Future.delayed(Duration(milliseconds: 30));
        expect(values, isEmpty);

        // After debounce duration
        await Future.delayed(Duration(milliseconds: 50));
        expect(values, equals(['abc']));
      });

      test('throttle transform limits callback frequency', () async {
        final scroll = 0.lx;
        final values = <int>[];
        LxWorker(
          scroll.transform(
            (s) => s.transform(_throttle(Duration(milliseconds: 50))),
          ),
          (v) {
            if (v is LxSuccess<int>) values.add(v.value);
          },
        );

        scroll.value = 1;
        scroll.value = 2; // Ignored
        scroll.value = 3; // Ignored

        await Future.delayed(Duration(milliseconds: 60));

        scroll.value = 4; // Should fire

        await Future.delayed(Duration(milliseconds: 10));
        expect(values, equals([1, 4]));
      });

      test('watch returns dispose closure', () async {
        final count = 0.lx;
        final values = <int>[];
        final watcher = LxWorker(count, (v) {
          values.add(v);
        });

        count.value = 1;
        await Future.delayed(Duration.zero);
        expect(values, equals([1]));

        watcher.dispose();

        count.value = 2;
        await Future.delayed(Duration.zero);
        expect(values, equals([1])); // No new value added
      });

      test('debounce dispose cancels timer', () async {
        final count = 0.lx;
        final values = <int>[];
        final dispose = LxWorker(
          count.transform(
            (s) => s.transform(_debounce(Duration(milliseconds: 50))),
          ),
          (v) {
            if (v is LxSuccess<int>) values.add(v.value);
          },
        );

        count.value = 1;
        dispose.dispose();

        await Future.delayed(Duration(milliseconds: 100));
        expect(values, isEmpty); // Debounce was cancelled
      });

      test('workers forward source errors to onError', () async {
        final source = _ErrorReactive<int>(0);

        Object? receivedError;
        final unwatch = LxWorker(
          source,
          (_) {},
          onError: (e, s) => receivedError = e,
        );

        source.addError('test error');
        await Future.delayed(Duration.zero);
        expect(receivedError, 'test error');

        unwatch.dispose();
        source.dispose();
      });
    });

    group('watch functions (advanced)', () {
      test('watch with skip skips first N events', () async {
        final count = 0.lx;
        final values = <int>[];

        final dispose =
            LxWorker(count.transform((s) => s.transform(_skip(2))), (
          v,
        ) {
          if (v is LxSuccess<int>) values.add(v.value);
        });

        count.value = 1;
        count.value = 2;
        count.value = 3;
        count.value = 4;

        await Future.delayed(Duration.zero);

        expect(values, equals([3, 4])); // First 2 skipped

        dispose.dispose();
      });

      test('watch with distinct emits only distinct values', () async {
        final count = 0.lx;
        final values = <int>[];

        final dispose = LxWorker(
          count.transform((s) => s.transform(_distinct())),
          (v) {
            if (v is LxSuccess<int>) values.add(v.value);
          },
        );

        count.value = 1;
        count.refresh(); // Same value, should be ignored
        count.value = 2;
        count.value = 2; // Same value, ignored
        count.value = 3;

        await Future.delayed(Duration.zero);

        expect(values, equals([1, 2, 3]));

        dispose.dispose();
      });

      test('debounce handles source stream completion', () async {
        final controller = StreamController<int>.broadcast();

        // Create a custom stream that we can close
        final values = <int>[];
        final transformed = controller.stream.transform(
          _debounce(Duration(milliseconds: 20)),
        );
        transformed.listen((v) => values.add(v));

        controller.add(1);

        // Close stream before debounce fires
        await controller.close();

        // The onDone should have cancelled the timer
        await Future.delayed(Duration(milliseconds: 50));
        // Value may or may not be added depending on timing, just verify no crash
      });

      test('throttle handles source stream completion', () async {
        final controller = StreamController<int>.broadcast();
        final values = <int>[];

        final transformed = controller.stream.transform(
          _throttle(Duration(milliseconds: 20)),
        );
        transformed.listen((v) => values.add(v));

        controller.add(1);
        await controller.close();

        // Should have handled onDone properly
        expect(values, equals([1]));
      });
    });
  });

  group('lx watch', () {
    setUp(() => Lx.enableWorkerStats = true);
    tearDown(() => Lx.enableWorkerStats = false);
    group('LxWorker', () {
      test('tracks synchronous execution', () async {
        final count = 0.lx;
        final watcher = LxWorker(count, (_) {});

        expect(watcher.value.runCount, 0);

        count.value++;

        // Wait for propagation (sync usually immediate but let's be safe)
        await Future.delayed(Duration.zero);

        expect(watcher.value.runCount, 1);
        expect(watcher.value.lastDuration, isNotNull);
        expect(watcher.value.isAsync, isFalse);
        expect(watcher.value.isProcessing, isFalse);
        expect(watcher.value.error, isNull);

        watcher.dispose(); // Dispose
      });

      test('tracks asynchronous execution', () async {
        final count = 0.lx;
        final completer = Completer<void>();

        final watcher = LxWorker(count, (_) async {
          await completer.future;
        });

        expect(watcher.value.runCount, 0);

        count.value++;
        await Future.delayed(Duration.zero);

        // Should be processing
        expect(watcher.value.isProcessing, isTrue);
        expect(watcher.value.isAsync, isTrue);
        expect(
          watcher.value.runCount,
          0,
        ); // Still running? or counts on completion?
        // Implementation increments AFTER completion.

        completer.complete();
        await Future.delayed(Duration.zero);

        expect(watcher.value.isProcessing, isFalse);
        expect(watcher.value.runCount, 1);
        expect(watcher.value.lastDuration >= Duration.zero, isTrue);

        watcher.dispose();
      });

      test('LxWorker implements close', () {
        final count = 0.lx;
        final watcher = LxWorker(count, (_) {});

        watcher.dispose();
        expect(watcher.isDisposed, isTrue);

        // Verify subscription is cancelled
        count.value = 1;

        // Stats should not update if disposed/cancelled properly
        // (This assumes listener removal works)
      });

      test('captures processing errors', () async {
        final count = 0.lx;
        final watcher = LxWorker(
          count,
          (_) {
            throw 'oops';
          },
          onProcessingError: (e, s) {
            // Suppress rethrow for test
          },
        );

        count.value++;
        await Future.delayed(Duration.zero);

        expect(watcher.value.runCount, 1);
        expect(watcher.value.error, 'oops');

        watcher.dispose();
      });

      test('records async processing errors and still reports them to the zone',
          () async {
        final reported = <Object>[];
        await runZonedGuarded(() async {
          final count = 0.lx;
          final completer = Completer<void>();

          final watcher = LxWorker(count, (_) async {
            await completer.future;
            throw 'async oops';
          });

          count.value++;
          await Future.delayed(Duration.zero);
          expect(watcher.value.isProcessing, isTrue);

          completer.complete();
          await Future.delayed(Duration.zero);

          expect(watcher.value.isProcessing, isFalse);
          expect(watcher.value.runCount, 1);
          expect(watcher.value.error, 'async oops');
          watcher.dispose();
        }, (error, _) => reported.add(error));
        expect(reported, ['async oops']);
      });

      test('dispose stops tracking', () async {
        final count = 0.lx;
        final watcher = LxWorker(count, (_) {});

        count.value++;
        await Future.delayed(Duration.zero);
        expect(watcher.value.runCount, 1);

        watcher.dispose(); // Explicit call to test disposal

        count.value++;
        await Future.delayed(Duration.zero);
        expect(watcher.value.runCount, 1); // Should not increment
      });

      test(
        'close ignores in-flight async completions after stream teardown',
        () async {
          final count = 0.lx;
          final completer = Completer<void>();
          final watcher = LxWorker(count, (_) async {
            await completer.future;
          });

          final sub = watcher.stream.listen((_) {});
          addTearDown(() async {
            await sub.cancel();
          });

          count.value++;
          await Future.delayed(Duration.zero);
          expect(watcher.value.isProcessing, isTrue);

          watcher.dispose();
          completer.complete();
          await Future.delayed(Duration.zero);
          await Future.delayed(Duration.zero);

          expect(watcher.isDisposed, isTrue);
          expect(watcher.value.runCount, 0);
          expect(watcher.value.isProcessing, isTrue);
        },
      );
    });
  });

  group('listener error delivery', () {
    group('Listener errors without reactive-error middleware', () {
      test('later listeners of the same value still run', () {
        final value = 0.lx;
        final seen = <String>[];
        value.addListener(() => seen.add('before'));
        value.addListener(() => throw StateError('first'));
        value.addListener(() => seen.add('after'));

        expect(() => value.value = 1, throwsStateError);
        expect(seen, ['before', 'after']);
      });

      test('the writer receives the first error and the zone the rest', () {
        final value = 0.lx;
        value.addListener(() => throw StateError('first'));
        value.addListener(() => throw ArgumentError('second'));

        Object? thrown;
        final reported = _zoneErrors(() {
          try {
            value.value = 1;
          } catch (error) {
            thrown = error;
          }
        });

        expect(thrown, isA<StateError>());
        expect(reported, [isA<ArgumentError>()]);
      });

      test('failures in separate queued values report each error once', () {
        final source = 0.lx;
        final first = LxComputed(() => source.value + 1);
        final second = LxComputed(() => source.value + 2);
        final third = LxComputed(() => source.value + 3);
        first.addListener(() => throw StateError('first'));
        second.addListener(() => throw ArgumentError('second'));
        final thirdValues = <int>[];
        third.addListener(() => thirdValues.add(third.value));

        Object? thrown;
        final reported = _zoneErrors(() {
          try {
            source.value = 1;
          } catch (error) {
            thrown = error;
          }
        });

        expect(thrown, isA<StateError>());
        expect(reported, [isA<ArgumentError>()]);
        expect(thirdValues, [4]);

        for (final value in [first, second, third]) {
          value.dispose();
        }
      });

      test('a batch delivers every queued value after a failure', () {
        final a = 0.lx;
        final b = 0.lx;
        final c = 0.lx;
        final doubled = LxComputed(() => c.value * 2);
        a.addListener(() => throw StateError('first'));
        b.addListener(() => throw ArgumentError('second'));
        final doubledValues = <int>[];
        doubled.addListener(() => doubledValues.add(doubled.value));

        Object? thrown;
        final reported = _zoneErrors(() {
          try {
            Lx.batch(() {
              a.value = 1;
              b.value = 1;
              c.value = 1;
            });
          } catch (error) {
            thrown = error;
          }
        });

        expect(thrown, isA<StateError>());
        expect(reported, [isA<ArgumentError>()]);
        expect(doubledValues, [2]);

        doubled.dispose();
      });

      test('listeners stop once a listener disposes the value', () {
        final value = 0.lx;
        final seen = <String>[];
        value.addListener(() => throw StateError('first'));
        value.addListener(value.dispose);
        value.addListener(() => seen.add('after dispose'));

        expect(() => value.value = 1, throwsStateError);
        expect(seen, isEmpty);
      });

      test('a value disposed by its listener skips the remaining ones', () {
        final value = 0.lx;
        final seen = <String>[];
        value.addListener(value.dispose);
        value.addListener(() => seen.add('after dispose'));

        value.value = 1;
        expect(seen, isEmpty);
      });
    });
  });

  group('listener status and graph edge cases', () {
    test(
      'addListener and removeListener only emit middleware hooks on actual membership changes',
      () async {
        final observer = _ListenerAndGraphObserver();
        Lx.addMiddleware(observer);
        addTearDown(() => Lx.removeMiddleware(observer));

        final count = 0.lx;
        void listenerA() {}
        void listenerB() {}

        count.addListener(listenerA);
        count.addListener(listenerA); // duplicate single
        expect(observer.adds, 1);

        count.addListener(listenerB);
        count.addListener(listenerB); // duplicate in set
        expect(observer.adds, 2);

        count.removeListener(() {}); // absent
        expect(observer.removes, 0);

        count.removeListener(listenerA);
        count.removeListener(listenerA); // already removed
        expect(observer.removes, 1);

        count.removeListener(listenerB);
        count.removeListener(listenerB); // already empty
        expect(observer.removes, 2);

        await count.dispose();
      },
    );

    test(
      'LxList.last on an empty list throws without observing index -1',
      () async {
        final list = <int>[].lx;
        final observer = _ListenerAndGraphObserver();
        Lx.addMiddleware(observer);
        addTearDown(() => Lx.removeMiddleware(observer));

        final computed = LxComputed<int>(() {
          try {
            return list.last;
          } on StateError {
            return -99;
          }
        });
        void listener() {}
        computed.addListener(listener);
        expect(computed.value, -99);

        // Adding a first element updates length -> recomputes to 7 cleanly.
        list.add(7);
        expect(computed.value, 7);

        computed.removeListener(listener);
        await computed.dispose();
        await list.dispose();
      },
    );

    test(
      'LxStatus.wait preserves stack trace on async error and LxStatus equality is symmetric across generic types',
      () async {
        final statusVar = LxVar<LxStatus<int>>(LxWaiting<int>());
        final originStack = StackTrace.fromString('#0 origin_marker');

        final waitFuture = statusVar.wait;
        scheduleMicrotask(() {
          statusVar.value = LxError<int>(StateError('async boom'), originStack);
        });

        StackTrace? caughtStack;
        try {
          await waitFuture;
          fail('Expected waitFuture to throw');
        } on StateError catch (_, st) {
          caughtStack = st;
        }
        expect(caughtStack.toString(), contains('origin_marker'));

        // Also test LxError with null stackTrace path.
        final noStackVar = LxVar<LxStatus<int>>(LxWaiting<int>());
        final noStackFuture = noStackVar.wait;
        scheduleMicrotask(() {
          noStackVar.value = LxError<int>(StateError('no stack'));
        });
        await expectLater(noStackFuture, throwsStateError);

        // Generic equality must be symmetric and consistent with hashCode.
        const LxStatus<num> numIdle = LxIdle<num>.retained(1);
        const LxStatus<int> intIdle = LxIdle<int>.retained(1);
        expect(numIdle == intIdle, isFalse);
        expect(intIdle == numIdle, isFalse);

        const LxStatus<num> numWaiting = LxWaiting<num>.retained(1);
        const LxStatus<int> intWaiting = LxWaiting<int>.retained(1);
        expect(numWaiting == intWaiting, isFalse);
        expect(intWaiting == numWaiting, isFalse);

        const LxStatus<num> numSuccess = LxSuccess<num>(1);
        const LxStatus<int> intSuccess = LxSuccess<int>(1);
        expect(numSuccess == intSuccess, isFalse);
        expect(intSuccess == numSuccess, isFalse);

        const LxStatus<num> numErr = LxError<num>('e');
        const LxStatus<int> intErr = LxError<int>('e');
        expect(numErr == intErr, isFalse);
        expect(intErr == numErr, isFalse);

        await statusVar.dispose();
        await noStackVar.dispose();
      },
    );

    test(
      'maybeNotifyGraphChange emits when dependencies drop to empty and when restored',
      () async {
        final observer = _ListenerAndGraphObserver();
        Lx.addMiddleware(observer);
        addTearDown(() => Lx.removeMiddleware(observer));

        final dep = 1.lx;
        var readDep = true;
        final computed = LxComputed<int>(() => readDep ? dep.value : 0);
        void listener() {}
        computed.addListener(listener);
        expect(observer.graphs.last, [dep]);

        // Transition from [dep] -> [].
        readDep = false;
        computed.refresh();
        expect(observer.graphs.last, isEmpty);

        // Transition back from [] -> [dep].
        readDep = true;
        computed.refresh();
        expect(observer.graphs.last, [dep]);

        computed.removeListener(listener);
        await computed.dispose();
        await dep.dispose();
      },
    );
  });

  group('completion observer error', () {
    void failOnSuccess(LxReadable<LxStatus<int>> source) {
      source.addListener(() {
        if (source.value is LxSuccess<int>) throw StateError('observer');
      });
    }

    test('a future reports an observer error when it completes', () async {
      late final LxFuture<int> future;
      final errors = await uncaughtBy(() async {
        final result = Completer<int>();
        future = LxFuture(result.future);
        failOnSuccess(future);
        result.complete(1);
      });

      expect(errors, [isStateError]);
      expect(future.value.valueOrNull, 1);
      await future.dispose();
    });

    test('an async computed reports an observer error when it completes',
        () async {
      late final LxAsyncComputed<int> computed;
      final errors = await uncaughtBy(() async {
        computed = LxAsyncComputed(() async => 1);
        failOnSuccess(computed);
      });

      expect(errors, [isStateError]);
      expect(await computed.wait, 1);
      await computed.dispose();
    });

    test('an eager computed failing on a completed future is reported',
        () async {
      final errors = await uncaughtBy(() async {
        final result = Completer<int>();
        final future = LxFuture(result.future);
        LxComputed(() {
          if (future.value is LxSuccess<int>) throw StateError('derived');
          return 0;
        }, eager: true)
            .addListener(() {});
        result.complete(1);
      });

      expect(errors, [isStateError]);
    });
  });

  group('triggered owner notification', () {
    final owner = Object();

    R asOwner<R>(R Function() body) =>
        runZoned(body, zoneValues: {LxSpi.triggerOwnerZoneKey: owner});

    setUp(LxSpi.enterTriggerOwner);
    tearDown(() {
      LxSpi.exitTriggerOwner();
      LevitReactiveMiddleware.clear();
    });

    test(
      'writing an LxVar inside a trigger owner emits once to stream and middleware',
      () async {
        final middleware = _SetCountingMiddleware();
        Lx.addMiddleware(middleware);

        final source = 0.lx;
        final streamEvents = <int>[];
        final listenerValues = <int>[];
        final sub = source.stream.listen(streamEvents.add);
        source.addListener(() => listenerValues.add(source.value));

        asOwner(() {
          source.value = 1;
        });
        await Future<void>.delayed(Duration.zero);

        expect(listenerValues, [1]);
        expect(streamEvents, [1]);
        expect(middleware.setCount, 1);

        await sub.cancel();
        await source.dispose();
      },
    );

    test(
      'writing inside a trigger owner does not double-compute eager LxComputed',
      () async {
        final source = 0.lx;
        var runs = 0;
        final derived = LxComputed(() {
          runs++;
          return source.value * 2;
        }, eager: true);
        final observed = <int>[];
        derived.addListener(() => observed.add(derived.value));
        expect(runs, 1);

        asOwner(() {
          source.value = 5;
        });

        expect(derived.value, 10);
        expect(runs, 2);
        expect(observed, [10]);

        await derived.dispose();
        await source.dispose();
      },
    );

    test(
      'writing a single LxMap key inside a trigger owner preserves unrelated entry channels',
      () async {
        final map = <String, int>{'a': 1, 'b': 2}.lx;
        var aNotifies = 0;
        var bNotifies = 0;
        final aEntry = map.entry('a')..addListener(() => aNotifies++);
        final bEntry = map.entry('b')..addListener(() => bNotifies++);

        asOwner(() {
          map['a'] = 10;
        });

        expect(aNotifies, 1);
        expect(bNotifies, 0);

        aEntry.removeListener(() {});
        bEntry.removeListener(() {});
        await map.dispose();
      },
    );
  });

  group('triggered work marking', () {
    final owner = Object();

    R asOwner<R>(R Function() body) =>
        runZoned(body, zoneValues: {LxSpi.triggerOwnerZoneKey: owner});

    setUp(LxSpi.enterTriggerOwner);
    tearDown(LxSpi.exitTriggerOwner);

    test('listeners of an owner write are marked and the owner is not', () {
      final source = 0.lx;
      final marks = <bool>[];
      source.addListener(() => marks.add(LxSpi.isTriggeredBy(owner)));

      asOwner(() {
        source.value++;
        Lx.batch(() {
          source.value++;
          expect(LxSpi.isTriggeredBy(owner), isFalse);
        });
        expect(LxSpi.isTriggeredBy(owner), isFalse);
      });

      expect(marks, [true, true]);
    });

    test('the mark survives an await in the listener and an async batch',
        () async {
      final source = 0.lx;
      final marks = <bool>[];
      source.addListener(() async {
        await null;
        marks.add(LxSpi.isTriggeredBy(owner));
      });

      await asOwner(() async {
        source.value++;
        await Lx.batchAsync(() async => source.value++);
        expect(LxSpi.isTriggeredBy(owner), isFalse);
      });
      await Future<void>.delayed(Duration.zero);

      expect(marks, [true, true]);
    });

    test('a write outside any owner is not marked', () {
      final source = 0.lx;
      final marks = <bool>[];
      source.addListener(() => marks.add(LxSpi.isTriggeredBy(owner)));
      source.value++;
      expect(marks, [false]);
    });

    test('a callback run as triggered work is marked across an await',
        () async {
      final marked = await LxSpi.runTriggered(owner, () async {
        await null;
        return LxSpi.isTriggeredBy(owner);
      });

      expect(marked, isTrue);
      expect(LxSpi.isTriggeredBy(owner), isFalse);
    });
  });
}
