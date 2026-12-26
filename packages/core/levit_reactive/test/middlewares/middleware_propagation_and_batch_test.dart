import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class TestBatchFilterMiddleware extends LevitReactiveMiddleware {
  final bool shouldProcessBatchFlag;
  final void Function(LevitReactiveBatch)? onBefore;
  final void Function(LevitReactiveBatch)? onAfter;

  TestBatchFilterMiddleware({
    this.shouldProcessBatchFlag = true,
    this.onBefore,
    this.onAfter,
  });

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) {
        if (!shouldProcessBatchFlag) {
          return next;
        }

        return () {
          onBefore?.call(change);
          try {
            return next();
          } finally {
            onAfter?.call(change);
          }
        };
      };
}

class _TrackingMiddleware extends LevitReactiveMiddleware {
  final String id;
  int beforeCount = 0;
  int afterCount = 0;
  bool shouldStopBefore = false;
  bool shouldStopAfter = false;

  _TrackingMiddleware(this.id);

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          // Check propagation flag at RUNTIME (inside closure)
          if (change.isPropagationStopped) {
            next(value);
            return;
          }

          beforeCount++;
          if (shouldStopBefore) {
            change.stopPropagation();
            // If we stop propagation, we usually mean "stop the chain".
            // To allow core to run, we must call next(), but flag is set.
            // Downstream middlewares check flag and pass-through.
          }

          try {
            next(value);
          } finally {
            // After hook
            // Check propagation again? If stopped during unwind?
            // Note: wrapper unwind means we are AFTER inner middlewares returned.
            // If inner middleware stopped propagation, we should see it?
            // But if we stopped it ourselves in 'before', it is still stopped.
            // Legacy: 'onAfter' ran even if 'stopPropagation' called?
            // Test says: mw1 runs after (since it processed).

            // Wait, if change.isPropagationStopped is true, do we run After?
            // Logic: if WE set pass-through initially (at start of method), we return 'next' and don't count.
            // If we are here, we passed 'before' check.
            // So we run 'after'.

            afterCount++;
            if (shouldStopAfter) change.stopPropagation();
          }
        };
      };

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) => next;

  void reset() {
    beforeCount = 0;
    afterCount = 0;
    shouldStopBefore = false;
    shouldStopAfter = false;
  }
}

class TestMutationMiddleware extends LevitReactiveMiddleware {
  int changeCount = 0;

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          next(value);
          changeCount++;
        };
      };
}

class TestBatchMiddleware extends LevitReactiveMiddleware {
  Function? onBatchCallback;

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) {
        if (onBatchCallback != null) {
          return onBatchCallback!(next, change);
        }
        return next;
      };
}

class _BatchOnlyMiddleware extends LevitReactiveMiddleware {
  final List<LevitReactiveBatch> batches = [];

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) {
        return () {
          final result = next();
          batches.add(change);
          return result;
        };
      };
}

class _ThrowingWaitingMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) {
        return (value) {
          if (value is LxWaiting) {
            throw StateError('waiting blocked');
          }
          next(value);
        };
      };
}

void main() {
  group('batch middleware', () {
    group('Middleware Batch Processing', () {
      setUp(() {
        Lx.clearMiddlewares();
      });

      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('shouldProcessBatch=true allows batch hooks', () {
        bool beforeCalled = false;
        bool afterCalled = false;

        Lx.addMiddleware(
          TestBatchFilterMiddleware(
            shouldProcessBatchFlag: true,
            onBefore: (_) => beforeCalled = true,
            onAfter: (_) => afterCalled = true,
          ),
        );

        Lx.batch(() {
          final i = LxInt(0);
          i.value = 1;
        });

        expect(beforeCalled, isTrue);
        expect(afterCalled, isTrue);
      });

      test('shouldProcessBatch=false prevents batch hooks', () {
        bool beforeCalled = false;
        bool afterCalled = false;

        Lx.addMiddleware(
          TestBatchFilterMiddleware(
            shouldProcessBatchFlag: false,
            onBefore: (_) => beforeCalled = true,
            onAfter: (_) => afterCalled = true,
          ),
        );

        Lx.batch(() {
          final i = LxInt(0);
          i.value = 1;
        });

        expect(beforeCalled, isFalse);
        expect(afterCalled, isFalse);
      });

      test('multiple middlewares respect their own shouldProcessBatch', () {
        bool mw1Called = false;
        bool mw2Called = false;

        // MW1: Allows batch
        Lx.addMiddleware(
          TestBatchFilterMiddleware(
            shouldProcessBatchFlag: true,
            onAfter: (_) => mw1Called = true,
          ),
        );

        // MW2: Denies batch
        Lx.addMiddleware(
          TestBatchFilterMiddleware(
            shouldProcessBatchFlag: false,
            onAfter: (_) => mw2Called = true,
          ),
        );

        Lx.batch(() {
          final i = LxInt(0);
          i.value = 1;
        });

        expect(mw1Called, isTrue);
        expect(mw2Called, isFalse);
      });
    });
  });

  group('middleware propagation', () {
    group('Middleware Propagation', () {
      late _TrackingMiddleware mw1;
      late _TrackingMiddleware mw2;

      setUp(() {
        mw1 = _TrackingMiddleware('1');
        mw2 = _TrackingMiddleware('2');
        Lx.clearMiddlewares();
        Lx.addMiddleware(mw1);
        Lx.addMiddleware(mw2);
      });

      tearDown(() {
        Lx.clearMiddlewares();
      });

      test('Normal flow notifies all middlewares', () {
        final count = 0.lx;
        count.value = 1;

        expect(mw1.beforeCount, equals(1));
        expect(mw2.beforeCount, equals(1));
        expect(mw1.afterCount, equals(1));
        expect(mw2.afterCount, equals(1));
      });

      test('stopPropagation in onSet (before) stops subsequent middlewares',
          () {
        mw1.shouldStopBefore = true;
        final count = 0.lx;
        count.value = 1;

        // MW1 runs
        expect(mw1.beforeCount, equals(1));
        // MW2 should be skipped (pass-through)
        expect(
          mw2.beforeCount,
          equals(0),
          reason: 'MW2 before should be skipped',
        );

        // Value still updates (core reached)
        expect(count.value, equals(1));

        // After hooks:
        expect(
          mw1.afterCount,
          equals(1),
          reason: 'MW1 after should run since it processed',
        );
        expect(
          mw2.afterCount,
          equals(0),
          reason: 'MW2 after should be skipped because passed through',
        );
      });

      test('stopPropagation in onSet (after) affects upstream in unwind', () {
        // MW2 (inner) stops propagation.
        // MW1 (outer) should see it?
        // If wrapper pattern, MW2 runs BEFORE MW1 in unwind.

        mw2.shouldStopAfter = true;
        final count = 0.lx;
        count.value = 1;

        expect(mw1.beforeCount, equals(1));
        expect(mw2.beforeCount, equals(1));

        expect(mw2.afterCount, equals(1));

        // MW1 sees propagation stopped? No, MW1 logic doesn't check 'isPropagationStopped' inside the wrapper closure.
        // It counts.
        // LEGACY behavior was separate loops.
        // NEW behavior: once `next()` returns, we are back in `mw1` closure.
        // `mw1` increments `afterCount` unconditionally in my impl above.

        // If we want to support stopping propagation UPSTREAM (during unwind), we must check flag.
        expect(mw1.afterCount, equals(1));
      });
    });
  });

  group('mutation', () {
    test('LxMap mutation triggers middleware', () {
      final map = LxMap<String, int>();
      final middleware = TestMutationMiddleware();
      Lx.addMiddleware(middleware);

      // Mutate map
      map['a'] = 1;

      Lx.removeMiddleware(middleware);

      expect(
        middleware.changeCount,
        equals(1),
        reason: 'Middleware should be notified of map mutation',
      );
    });

    test('LxInt mutation triggers middleware', () {
      final i = LxInt(0);
      final middleware = TestMutationMiddleware();
      Lx.addMiddleware(middleware);

      // Mutate int
      i.value = 1;

      Lx.removeMiddleware(middleware);

      expect(middleware.changeCount, equals(1));
    });
  });

  group('batch middleware', () {
    group('Batch async with middleware', () {
      test('awaits middleware-wrapped batch execution', () async {
        final middleware = TestBatchMiddleware();
        Lx.addMiddleware(middleware);

        final source = 0.lx;
        var middlewareCalled = false;

        middleware.onBatchCallback = (next, change) {
          middlewareCalled = true;
          return () async {
            final result = next();
            if (result is Future) {
              return await result;
            }
            return result;
          };
        };

        await Lx.batchAsync(() async {
          source.value = 10;
          await Future.delayed(Duration(milliseconds: 10));
          source.value = 20;
        });

        expect(middlewareCalled, true);
        expect(source.value, 20);

        Lx.removeMiddleware(middleware);
        source.dispose();
      });

      test('middleware can transform batch result', () async {
        final middleware = TestBatchMiddleware();
        Lx.addMiddleware(middleware);

        var transformCalled = false;

        middleware.onBatchCallback = (next, change) {
          return () async {
            transformCalled = true;
            final result = next();
            if (result is Future) {
              return await result;
            }
            return result;
          };
        };

        final result = await Lx.batchAsync(() async {
          await Future.delayed(Duration(milliseconds: 10));
          return 42;
        });

        expect(transformCalled, true);
        expect(result, 42);

        Lx.removeMiddleware(middleware);
      });
    });
  });

  group('propagation and batch middleware', () {
    tearDown(() {
      Lx.clearMiddlewares();
    });

    group('Batch-only middleware recording', () {
      test('records refresh and collection entry updates inside Lx.batch', () {
        final mw = _BatchOnlyMiddleware();
        Lx.addMiddleware(mw);

        final counter = 1.lx;
        final map = <String, int>{'a': 1}.lx;
        final entry = map.entry('a');
        var entryEvents = 0;
        entry.addListener(() => entryEvents++);

        Lx.batch(() {
          counter.refresh();
          map['a'] = 2;
        });

        expect(entryEvents, 1);
        expect(mw.batches, isNotEmpty);
        expect(mw.batches.last.length, greaterThanOrEqualTo(2));

        map.dispose();
        counter.dispose();
      });
    });

    group('Topological propagation ordering and recovery', () {
      test(
        'dequeues shallower sources ahead of deeper computeds and skips nulled slots',
        () {
          final a = 0.lx;
          final b = 0.lx;
          final c = 0.lx;
          final d1 = LxComputed(() => a.value + 1);
          final d2 = LxComputed(() => d1.value + 1);
          final log = <String>[];

          // Subscribe d2 -> d1 -> a first so d1 (depth 1) enqueues before b (depth 0).
          d1.addListener(() {
            log.add('d1:${d1.value}');
          });
          d2.addListener(() {
            log.add('d2:${d2.value}');
            if (d2.value == 3) {
              c.value = 1;
            }
          });
          a.addListener(() {
            if (a.value == 1) {
              b.value = 1;
            }
          });
          b.addListener(() {
            log.add('b:${b.value}');
          });
          c.addListener(() {
            log.add('c:${c.value}');
          });

          // Prime computeds so their dependency edges and depths are established.
          expect(d2.value, 2);

          a.value = 1;

          expect(log, containsAllInOrder(['b:1', 'd1:2', 'd2:3', 'c:1']));

          d2.dispose();
          d1.dispose();
          a.dispose();
          b.dispose();
          c.dispose();
        },
      );

      test('a listener error still delivers the rest of the update', () {
        final a = 0.lx;
        final b = 0.lx;
        final c = 0.lx;
        var cCount = 0;

        a.addListener(() {});
        a.addListener(() {
          b.value = a.value;
          c.value = a.value;
        });
        b.addListener(() {
          if (b.value == 1) throw StateError('listener failure');
        });
        c.addListener(() => cCount++);

        expect(() => a.value = 1, throwsStateError);
        // `c` was queued behind the failing listener and is still notified.
        expect(cCount, 1);

        c.value = 2;
        expect(cCount, 2);

        a.dispose();
        b.dispose();
        c.dispose();
      });
    });

    group('Async computed waiting transition failure', () {
      test('cleans up execution state when emitting LxWaiting throws',
          () async {
        final source = 1.lx;
        final computed = LxComputed.async(
          () async => source.value * 10,
          initial: 0,
        );
        final mw = _ThrowingWaitingMiddleware();
        Lx.addMiddleware(mw);

        void noop() {}
        expect(() => computed.addListener(noop), throwsStateError);

        Lx.clearMiddlewares();
        computed.removeListener(noop);
        await computed.dispose();
        await source.dispose();
      });
    });
  });
}
