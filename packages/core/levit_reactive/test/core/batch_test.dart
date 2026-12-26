import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class TestBatchHookMiddleware extends LevitReactiveMiddleware {
  final void Function() onStart;
  final void Function() onEnd;

  TestBatchHookMiddleware({required this.onStart, required this.onEnd});

  @override
  LevitReactiveOnBatch? get onBatch => (next, change) {
        return () {
          onStart();
          // ignore: prefer_typing_uninitialized_variables
          var result;
          try {
            result = next();
          } catch (e) {
            onEnd();
            rethrow;
          }

          if (result is Future) {
            return result.whenComplete(onEnd);
          } else {
            onEnd();
            return result;
          }
        };
      };
}

class _PassThroughMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet get onSet => (next, reactive, change) => next;
  @override
  LevitReactiveOnBatch get onBatch => (next, change) => next;
}

final class _RecordingMiddleware extends LevitReactiveMiddleware {
  _RecordingMiddleware({
    this.onSetHook,
    this.onInitHook,
  });

  final LevitReactiveOnSet? onSetHook;
  final void Function(LxReactive)? onInitHook;
  int setCount = 0;

  @override
  LevitReactiveOnSet? get onSet =>
      onSetHook ??
      (next, reactive, change) => (value) {
            setCount++;
            next(value);
          };

  @override
  void Function(LxReactive reactive)? get onInit => onInitHook;
}

final class _ThrowingDisposeMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnDispose? get onDispose => (next, reactive) => () {
        next();
        throw StateError('dispose failed');
      };
}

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

class ErrorMiddleware extends LevitReactiveMiddleware {
  Object? lastError;
  @override
  void Function(Object, StackTrace?, LxReactive?)? get onReactiveError =>
      (e, s, c) => lastError = e;
}

void main() {
  group('batch', () {
    group('Transactional Batching', () {
      test('Lx.batch groups multiple notifications into one', () {
        final a = 0.lx;
        final b = 0.lx;
        int aNotifyCount = 0;
        int bNotifyCount = 0;

        a.addListener(() => aNotifyCount++);
        b.addListener(() => bNotifyCount++);

        Lx.batch(() {
          a.value = 1;
          a.value = 2;
          b.value = 10;

          expect(aNotifyCount, 0, reason: 'Should not notify during batch');
          expect(bNotifyCount, 0, reason: 'Should not notify during batch');
        });

        expect(aNotifyCount, 1, reason: 'Should notify once after batch for a');
        expect(bNotifyCount, 1, reason: 'Should notify once after batch for b');
        expect(a.value, 2);
        expect(b.value, 10);
      });

      test('Lx.isBatching returns correct state', () {
        expect(Lx.isBatching, isFalse);
        Lx.batch(() {
          expect(Lx.isBatching, isTrue);
        });
        expect(Lx.isBatching, isFalse);
      });

      test('Nested batches are supported and notify once at the end', () {
        final a = 0.lx;
        int notifyCount = 0;
        a.addListener(() => notifyCount++);

        Lx.batch(() {
          a.value = 1;
          Lx.batch(() {
            a.value = 2;
          });
          expect(notifyCount, 0,
              reason: 'Should not notify during nested batch');
        });

        expect(
          notifyCount,
          1,
          reason: 'Should notify exactly once after outer batch',
        );
      });
      test('Deeply nested batches work and notify once at the outermost end',
          () {
        final a = 0.lx;
        int notifyCount = 0;
        a.addListener(() => notifyCount++);

        Lx.batch(() {
          a.value = 1;
          Lx.batch(() {
            a.value = 2;
            Lx.batch(() {
              a.value = 3;
              Lx.batch(() {
                a.value = 4;
              });
            });
          });
          expect(notifyCount, 0);
        });

        expect(notifyCount, 1);
        expect(a.value, 4);
      });

      test(
        'Errors in batch still trigger notifications for successful updates',
        () {
          final a = 0.lx;
          int notifyCount = 0;
          a.addListener(() => notifyCount++);

          try {
            Lx.batch(() {
              a.value = 1;
              throw Exception('fail');
            });
          } catch (_) {}

          expect(a.value, 1);
          expect(notifyCount, 1, reason: 'Should notify even if batch errored');
        },
      );

      test('Lx.batch returns value from callback', () {
        final a = 0.lx;
        final b = 0.lx;

        final result = Lx.batch(() {
          a.value = 10;
          b.value = 20;
          return a.value + b.value;
        });

        expect(result, 30);
        expect(a.value, 10);
        expect(b.value, 20);
      });

      test('Lx.batch can return any type', () {
        final name = ''.lx;

        final greeting = Lx.batch(() {
          name.value = 'Alice';
          return 'Hello, ${name.value}!';
        });

        expect(greeting, 'Hello, Alice!');

        // Test returning an object
        final data = Lx.batch(() {
          return {'name': name.value, 'count': 42};
        });

        expect(data, {'name': 'Alice', 'count': 42});
      });

      test('Lx.batch with void callback works correctly', () {
        final a = 0.lx;
        int notifyCount = 0;
        a.addListener(() => notifyCount++);

        // void callback still works
        Lx.batch(() {
          a.value = 5;
        });

        expect(a.value, 5);
        expect(notifyCount, 1);
      });
    });

    group('Batch with LxComputed', () {
      test('LxComputed recomputes after batch completes', () async {
        final a = 1.lx;
        final b = 2.lx;
        int computeCount = 0;

        final sum = LxComputed(() {
          computeCount++;
          return a.value + b.value;
        });

        // The constructor computes once; an unchanged read reuses that value.
        expect(sum.value, 3);
        expect(computeCount, 1);

        // Batch update
        Lx.batch(() {
          a.value = 10;
          b.value = 20;
        });

        // Stream subscriptions in Dart are async, so we need to await microtask
        await Future.microtask(() {});

        // Access the computed value after batch
        expect(sum.value, 30);
        // Computed may recompute per stream event (implementation detail)
        expect(computeCount, greaterThan(1));

        sum.dispose();
      });

      test(
        'LxComputed notifies after batch with multiple dependency changes',
        () async {
          final x = 0.lx;
          final y = 0.lx;

          final product = LxComputed(() => x.value * y.value);
          int notifyCount = 0;
          product.addListener(() => notifyCount++);
          await Future.microtask(() {}); // Wait for listener to activate

          // Initial access to set up dependency tracking
          expect(product.value, 0);

          Lx.batch(() {
            x.value = 5;
            y.value = 6;
            x.value = 7; // Multiple changes to same var
          });

          // Wait for stream events to propagate
          await Future.delayed(Duration(milliseconds: 10));

          expect(product.value, 42); // 7 * 6
          // Note: listener count depends on implementation (may be >1 due to stream events)
          expect(notifyCount, greaterThanOrEqualTo(1));

          product.dispose();
        },
      );

      test('Chained LxComputed updates correctly after batch', () async {
        final base = 1.lx;
        final doubled = LxComputed(() => base.value * 2);
        final quadrupled = LxComputed(() => doubled.value * 2);

        // Initial access
        expect(doubled.value, 2);
        expect(quadrupled.value, 4);

        Lx.batch(() {
          base.value = 5;
          base.value = 10;
        });

        // Wait for stream events to propagate through the chain
        await Future.delayed(const Duration(milliseconds: 10));

        expect(doubled.value, 20);
        expect(quadrupled.value, 40);

        doubled.dispose();
        quadrupled.dispose();
      });
    });

    group('Batch async behavior (documentation test)', () {
      test(
        'Async code after await is NOT batched - demonstrates sync-only behavior',
        () async {
          final a = 0.lx;
          final b = 0.lx;
          int aNotifyCount = 0;
          int bNotifyCount = 0;

          a.addListener(() => aNotifyCount++);
          b.addListener(() => bNotifyCount++);

          // This demonstrates the anti-pattern mentioned in docs
          // The batch completes synchronously, so `b.value = 2` after await
          // is NOT batched
          Lx.batch(() async {
            a.value = 1; // This IS batched
            await Future.delayed(const Duration(milliseconds: 10));
            b.value = 2; // This is NOT batched - batch already completed!
          });

          // Immediately after Lx.batch returns (synchronously):
          // - `a` should have been updated and batch should have notified once
          expect(a.value, 1);
          expect(aNotifyCount, 1);

          // Wait for the async operation to complete
          await Future.delayed(const Duration(milliseconds: 50));

          // Now `b` has been updated OUTSIDE the batch
          expect(b.value, 2);
          expect(bNotifyCount, 1); // `b` notified independently, not batched
        },
      );

      test('Synchronous batch completes before async callbacks', () async {
        final values = <String>[];
        final x = 'initial'.lx;

        x.addListener(() => values.add('listener: ${x.value}'));

        Lx.batch(() async {
          x.value = 'sync';
          values.add('batch: sync');

          // Schedule async work (will run after batch completes)
          Future.microtask(() {
            values.add('microtask');
          });
        });

        values.add('after batch');

        // At this point, batch has completed synchronously
        expect(values, ['batch: sync', 'listener: sync', 'after batch']);

        // Wait for microtask
        await Future.delayed(Duration.zero);
        expect(values.last, 'microtask');
      });
      test('Batch notifies multiple listeners in loop', () {
        final a = 0.lx;
        final b = 0.lx;

        // We want to ensure the loop in batch() that iterates over the unique notifiers
        // is covered. We use two different reactives to ensure the Set iteration happens.
        int notifyCount = 0;
        a.addListener(() => notifyCount++);
        b.addListener(() => notifyCount++);

        Lx.batch(() {
          a.value = 1;
          b.value = 2;
        });

        expect(notifyCount, 2);
      });
    });
  });

  group('batch async', () {
    group('Lx.batchAsync', () {
      test('suppresses notifications during async gaps', () async {
        final a = 0.lx;
        final b = 0.lx;
        int notifications = 0;

        // Listen to both
        a.addListener(() => notifications++);
        b.addListener(() => notifications++);

        await Lx.batchAsync(() async {
          a.value = 1;
          // Should be 0 here as we utilize Zone batching
          expect(notifications, 0, reason: 'Should not notify immediately');

          await Future.delayed(Duration.zero);

          b.value = 1;
          expect(notifications, 0, reason: 'Should not notify after async gap');
        });

        // Should happen after batch completes
        expect(notifications, 2, reason: 'Should flush all notifications');
      });

      test('flushes notifications even on error', () async {
        final a = 0.lx;
        int notifications = 0;
        a.addListener(() => notifications++);

        try {
          await Lx.batchAsync(() async {
            a.value = 1;
            await Future.delayed(Duration.zero);
            throw Exception('Test Error');
          });
        } catch (_) {
          // Expected
        }

        expect(
          notifications,
          1,
          reason: 'Should flush notifications in finally block',
        );
        expect(a.value, 1);
      });

      test('supports nested sync transactions', () async {
        final a = 0.lx;
        final b = 0.lx;
        int aNotifications = 0;
        int bNotifications = 0;
        a.addListener(() => aNotifications++);
        b.addListener(() => bNotifications++);

        await Lx.batchAsync(() async {
          a.value = 1;

          Lx.batch(() {
            b.value = 1;
            b.value = 2; // Should only notify once for 'b'
          });

          // Lx.batch (sync) uses the GLOBAL batch state, which currently pushes to _batchedNotifiers.
          // However, our LevitReactiveNotifier.notify checks 'asyncBatch' (Zone) FIRST.
          // So even inside Lx.batch(), the Zone check wins if we prioritize it.
          //
          // Let's verify existing behavior:
          // LevitReactiveNotifier.notify implementation puts Zone check (0) BEFORE Sync check (1).
          // So 'b' updates inside sync batch will ACTUALLY be captured by the ASYNC batch
          // because the Zone is still active!
          // This effectively "promotes" the sync batch content to the surrounding async batch.

          expect(aNotifications, 0);
          expect(
            bNotifications,
            0,
            reason: 'Sync batch should merge into async batch context',
          );
        });

        expect(aNotifications, 1);
        expect(
          bNotifications,
          1,
        ); // Only 1 notification for b (last valid value, deduped)
      });
      test('triggers middleware hooks', () async {
        int startCount = 0;
        int endCount = 0;

        final middleware = TestBatchHookMiddleware(
          onStart: () => startCount++,
          onEnd: () => endCount++,
        );

        Lx.addMiddleware(middleware);

        try {
          await Lx.batchAsync(() async {
            expect(
              startCount,
              1,
              reason: 'onBatchStart should be called before execution',
            );
            expect(
              endCount,
              0,
              reason: 'onBatchEnd should NOT be called during execution',
            );
            await Future.delayed(Duration.zero);
          });

          expect(startCount, 1);
          expect(
            endCount,
            1,
            reason: 'onBatchEnd should be called after execution',
          );
        } finally {
          Lx.removeMiddleware(middleware);
        }
      });

      test('flushes batched notifiers after async batch completes', () async {
        final source1 = 0.lx;
        final source2 = 1.lx;
        var notifyCount1 = 0;
        var notifyCount2 = 0;

        source1.addListener(() => notifyCount1++);
        source2.addListener(() => notifyCount2++);

        await Lx.batchAsync(() async {
          source1.value = 10;
          await Future.delayed(Duration(milliseconds: 10));
          source2.value = 20;

          // Notifications should be batched
          expect(notifyCount1, 0);
          expect(notifyCount2, 0);
        });

        // After batch completes, notifiers should be flushed
        expect(notifyCount1, 1);
        expect(notifyCount2, 1);
        expect(source1.value, 10);
        expect(source2.value, 20);
      });
    });
  });

  group('async batch isolation', () {
    for (final withMiddleware in [false, true]) {
      group('async isolation middleware=$withMiddleware', () {
        LevitReactiveMiddleware? middleware;
        setUp(() {
          if (withMiddleware) {
            middleware = Lx.addMiddleware(_PassThroughMiddleware());
          }
        });
        tearDown(() {
          if (middleware != null) Lx.removeMiddleware(middleware!);
        });
        for (final reverse in [false, true]) {
          test(
            'concurrent batches flush independently reverse=$reverse',
            () async {
              final a = 0.lx;
              final b = 0.lx;
              final outside = 0.lx;
              final events = <String>[];
              a.addListener(() => events.add('a'));
              b.addListener(() => events.add('b'));
              outside.addListener(() => events.add('outside'));
              final releaseA = Completer<void>();
              final releaseB = Completer<void>();
              final first = Lx.batchAsync(() async {
                a.value = 1;
                expect(Lx.isBatching, isTrue);
                await releaseA.future;
                a.value = 2;
              });
              final second = Lx.batchAsync(() async {
                b.value = 1;
                await releaseB.future;
                b.value = 2;
              });
              expect(Lx.isBatching, isFalse);
              outside.value = 1;
              expect(events, ['outside']);
              (reverse ? releaseB : releaseA).complete();
              await (reverse ? second : first);
              expect(events, ['outside', reverse ? 'b' : 'a']);
              (reverse ? releaseA : releaseB).complete();
              await (reverse ? first : second);
              expect(events, [
                'outside',
                reverse ? 'b' : 'a',
                reverse ? 'a' : 'b',
              ]);
              a.dispose();
              b.dispose();
              outside.dispose();
            },
          );
        }
        test(
          'an unrelated async batch preserves synchronous nested writes',
          () async {
            final trigger = 0.lx;
            final target = 0.lx;
            addTearDown(trigger.dispose);
            addTearDown(target.dispose);
            final events = <String>[];
            trigger.addListener(() {
              events.add('before');
              target.value++;
              target.value++;
              events.add('after');
            });
            target.addListener(() => events.add('target ${target.value}'));

            final release = Completer<void>();
            final pending = Lx.batchAsync(() => release.future);
            try {
              expect(Lx.isBatching, isFalse);
              trigger.value++;
              expect(events, ['before', 'target 1', 'target 2', 'after']);
            } finally {
              release.complete();
              await pending;
            }
            expect(events, hasLength(4));
          },
        );
        test(
          'concurrent batches share values but own notification boundaries',
          () async {
            final source = 0.lx;
            final values = <int>[];
            source.addListener(() => values.add(source.value));
            final firstRelease = Completer<void>();
            final secondRelease = Completer<void>();
            final first = Lx.batchAsync(() async {
              source.value = 1;
              await firstRelease.future;
            });
            final second = Lx.batchAsync(() async {
              source.value = 2;
              await secondRelease.future;
              source.value = 3;
            });
            firstRelease.complete();
            await first;
            expect(values, [2]);
            secondRelease.complete();
            await second;
            expect(values, [2, 3]);
            source.dispose();
          },
        );
        test(
          'listener failure closes the context and clears pending delivery',
          () async {
            final source = 0.lx;
            void fail() => throw StateError('listener');
            source.addListener(fail);
            await expectLater(
              Lx.batchAsync(() async {
                source.value = 1;
              }),
              throwsStateError,
            );
            expect(Lx.isBatching, isFalse);
            source.removeListener(fail);
            var delivered = 0;
            source.addListener(() => delivered++);
            source.value = 2;
            expect(delivered, 1);
            source.dispose();
          },
        );
        test('outside write to the same source is immediately visible',
            () async {
          final a = 0.lx;
          final values = <int>[];
          a.addListener(() => values.add(a.value));
          final release = Completer<void>();
          final work = Lx.batchAsync(() async {
            a.value = 1;
            await release.future;
          });
          a.value = 2;
          expect(values, [2]);
          release.complete();
          await work;
          expect(values, [2, 2]);
          a.dispose();
        });
        test('escaped work skips closed contexts', () async {
          final a = 0.lx;
          var changes = 0;
          a.addListener(() => changes++);
          final release = Completer<void>();
          late Future<void> escaped;
          await Lx.batchAsync(() async {
            escaped = release.future.then((_) {
              expect(Lx.isBatching, isFalse);
              a.value = 1;
            });
          });
          release.complete();
          await escaped;
          expect(changes, 1);
          a.dispose();
        });
        test('sync boundary returning a future closes immediately', () async {
          final source = 0.lx;
          final release = Completer<void>();
          final work = Lx.batch(() {
            source.value = 1;
            return release.future.then((_) {
              expect(Lx.isBatching, isFalse);
              source.value = 2;
            });
          });
          release.complete();
          await work;

          source.dispose();
        });
        test('escaped nested batch does not duplicate history', () async {
          final source = 0.lx;
          final release = Completer<void>();
          late Future<void> escaped;
          await Lx.batchAsync(() async {
            escaped = Lx.batchAsync(() async {
              source.value = 1;
              await release.future;
              source.value = 2;
            });
          });
          release.complete();
          await escaped;

          source.dispose();
        });
        test('escaped work finds an enclosing open context', () async {
          final source = 0.lx;
          var changes = 0;
          source.addListener(() => changes++);
          final release = Completer<void>();
          late Future<void> escaped;
          await Lx.batchAsync(() async {
            await Lx.batchAsync(() async {
              escaped = release.future.then((_) {
                expect(Lx.isBatching, isTrue);
                source.value = 1;
              });
            });
            release.complete();
            await escaped;
            expect(changes, 0);
          });
          expect(changes, 1);
          source.dispose();
        });
        test(
          'sync errors finish history and empty escaped batches add nothing',
          () async {
            final source = 0.lx;
            expect(
              () => Lx.batch(() {
                source.value = 1;
                throw StateError('sync');
              }),
              throwsStateError,
            );
            final release = Completer<void>();
            late Future<void> child;
            await Lx.batchAsync(() async {
              child = Lx.batchAsync(() async {
                source.value = 2;
                await release.future;
              });
            });
            release.complete();
            await child;
            source.dispose();
          },
        );
        test('nested failure flushes ordered diamond graph once', () async {
          final a = 1.lx;
          final b = LxComputed(() => a.value * 2)..addListener(() {});
          final c = LxComputed(() => a.value + 3)..addListener(() {});
          final total = LxComputed(() => b.value + c.value);
          final seen = <int>[];
          total.addListener(() => seen.add(total.value));
          await expectLater(
            Lx.batchAsync(() async {
              a.value = 2;
              await Lx.batchAsync(() async {
                Lx.batch(() {
                  a.value = 3;
                });
                throw StateError('failure');
              });
            }),
            throwsStateError,
          );
          expect(seen, [12]);
          expect(Lx.isBatching, isFalse);
          a.value = 4;
          expect(seen.last, 15);

          total.dispose();
          b.dispose();
          c.dispose();
          a.dispose();
        });
      });
    }
  });

  group('batched invalidation and reentry', () {
    tearDown(Lx.clearMiddlewares);

    test('listener changes during dispatch apply on the next write', () async {
      final source = 0.lx;
      addTearDown(source.dispose);
      final events = <String>[];
      void removed() => events.add('removed');
      void added() => events.add('added');
      source.addListener(() {
        events.add('first');
        source.removeListener(removed);
        source.addListener(added);
      });
      source.addListener(removed);
      source.addListener(() => events.add('last'));
      source.value = 1;
      expect(events, ['first', 'removed', 'last']);
      events.clear();
      source.value = 2;
      expect(events, ['first', 'last', 'added']);
    });

    test(
      'LxComputed recomputes after same-turn collection mutation before activation',
      () async {
        final list = [1, 2].lx;
        final first = LxComputed(() => list[0]);
        expect(first.value, 1);

        list[0] = 99;
        void listener() {}
        first.addListener(listener);
        expect(first.value, 99);

        first.removeListener(listener);
        await first.dispose();
        await list.dispose();
      },
    );

    test(
      'disposed LxVar ignores value writes, mutate, updateValue, and restore',
      () async {
        final value = 1.lx;
        void Function(int)? savedRestore;
        final mw = _RecordingMiddleware(
          onSetHook: (next, reactive, change) => (v) {
            savedRestore = (int prev) => change.restore?.call(prev);
            next(v);
          },
        );
        Lx.addMiddleware(mw);
        value.value = 2;
        final stream = value.stream;
        final sub = stream.listen((_) {});
        await value.dispose();

        value.value = 3;
        value.mutate((_) => fail('mutate should not execute after close'));
        value.updateValue(
            (_) => fail('updateValue should not execute after close'));
        savedRestore?.call(0);

        expect(value.value, 2);
        await sub.cancel();
      },
    );

    test(
      'single-listener re-entrant updates switch to iterative propagation without stack overflow',
      () async {
        final counter = 0.lx;
        counter.addListener(() {
          if (counter.value < 500) {
            counter.value++;
          }
        });

        counter.value = 1;
        expect(counter.value, 500);
        await counter.dispose();
      },
    );

    test(
      'closing a reactive collects synchronous checkActive errors into LxCleanupException',
      () async {
        final upstream = LxVar<int>(
          0,
          onCancel: () => throw StateError('upstream onCancel failure'),
        );
        final computed = LxComputed(() => upstream.value + 1);
        void listener() {}
        computed.addListener(listener);

        await expectLater(
          computed.dispose(),
          throwsA(
            isA<LxCleanupException>().having(
              (e) => e.failures.single.error,
              'error',
              isA<StateError>(),
            ),
          ),
        );
        await expectLater(
            computed.dispose(), throwsA(isA<LxCleanupException>()));
        await upstream.dispose();
      },
    );

    test(
      'closing a reactive wraps async binding failure with synchronous checkActive errors',
      () async {
        final controller = StreamController<int>(
          onCancel: () => Future<void>.error(StateError('async cancel error')),
        );
        final value = LxVar<int>(
          0,
          onListen: () {},
        );
        value.bind(controller.stream);
        void listener() {}
        value.addListener(listener);
        await expectLater(
          value.dispose(),
          throwsA(isA<LxCleanupException>()),
        );
        await controller.close();
      },
    );

    test(
      'replacing a tokenized middleware does not duplicate execution and removeByToken clears sibling tokens',
      () async {
        final mw1 = _RecordingMiddleware();
        final mw2 = _RecordingMiddleware();

        Lx.addMiddleware(mw1, token: 't1');
        Lx.addMiddleware(mw1, token: 't1_alias');
        Lx.addMiddleware(mw2, token: 't2');

        // Replace t1 with already-registered mw2 while mw1 still has t1_alias.
        Lx.addMiddleware(mw2, token: 't1');
        final counter = 0.lx;
        counter.value = 1;
        expect(mw1.setCount, 1);
        expect(mw2.setCount, 1);

        // Replace t1_alias with mw2 when mw1 has no remaining tokens.
        Lx.addMiddleware(mw2, token: 't1_alias');
        counter.value = 2;
        expect(mw1.setCount, 1);
        expect(mw2.setCount, 2);

        // removeByToken clears all tokens bound to mw2 so re-adding works.
        expect(Lx.removeMiddlewareByToken('t1'), isTrue);
        expect(Lx.containsMiddlewareToken('t2'), isFalse);
        expect(Lx.containsMiddlewareToken('t1_alias'), isFalse);

        Lx.addMiddleware(mw2, token: 't2');
        counter.value = 3;
        expect(mw2.setCount, 3);
        await counter.dispose();
      },
    );

    test(
      're-entrant middleware mutation during onInit iterates safely over snapshot',
      () async {
        late _RecordingMiddleware removable;
        final events = <String>[];
        removable = _RecordingMiddleware(
          onInitHook: (_) {
            events.add('first');
            Lx.removeMiddleware(removable);
          },
        );
        final second = _RecordingMiddleware(
          onInitHook: (_) => events.add('second'),
        );
        Lx.addMiddleware(removable);
        Lx.addMiddleware(second);

        final x = 0.lx;
        expect(events, ['first', 'second']);
        await x.dispose();
      },
    );

    test(
      'borrowed entry exists throws StateError when underlying collection is closed',
      () async {
        final map = {'a': 1}.lx;
        final entry = map.entry('a');
        expect(entry.exists, isTrue);
        await map.dispose();
        expect(() => entry.exists, throwsStateError);
      },
    );

    test(
      'replacing one shared middleware token appends the new middleware while preserving the other token',
      () async {
        final mw1 = _RecordingMiddleware();
        final mw2 = _RecordingMiddleware();
        final tokA = Object();
        final tokB = Object();
        Lx.addMiddleware(mw1, token: tokA);
        Lx.addMiddleware(mw1, token: tokB);
        Lx.addMiddleware(mw2, token: tokA);
        expect(Lx.containsMiddleware(mw1), isTrue);
        expect(Lx.containsMiddleware(mw2), isTrue);
        Lx.removeMiddlewareByToken(tokA);
        Lx.removeMiddlewareByToken(tokB);
      },
    );

    test(
      'LxStream onDone close failure is routed to the active zone handler',
      () async {
        final mw = _ThrowingDisposeMiddleware();
        Lx.addMiddleware(mw);
        addTearDown(() => Lx.removeMiddleware(mw));
        final zoneErrors = <Object>[];
        await runZonedGuarded(
          () async {
            final controller = StreamController<int>();
            final stream = LxStream<int>(
              controller.stream,
              completionPolicy: LxStreamCompletionPolicy.close,
            );
            void listener() {}
            stream.addListener(listener);
            await controller.close();
            await Future<void>.delayed(const Duration(milliseconds: 20));
          },
          (error, _) => zoneErrors.add(error),
        );
        expect(zoneErrors, isNotEmpty);
      },
    );
  });

  group('nested batch', () {
    group('Nested Batch Composability', () {
      test('Lx.batchAsync inside Lx.batchAsync (deduplicates updates)',
          () async {
        final a = 0.lx;
        int count = 0;
        a.addListener(() => count++);

        await Lx.batchAsync(() async {
          a.value = 1;
          await Lx.batchAsync(() async {
            a.value = 2;
            await Future.delayed(Duration.zero);
          });
        });

        // Should only notify once with final value
        expect(count, 1);
        expect(a.value, 2);
      });

      test('Lx.batch inside Lx.batchAsync (merges into async batch)', () async {
        final a = 0.lx;
        int count = 0;
        a.addListener(() => count++);

        await Lx.batchAsync(() async {
          Lx.batch(() {
            a.value = 1;
          });
          await Future.delayed(Duration.zero);
          // Still in async batch, should not have notified yet
          expect(count, 0);
        });

        expect(count, 1);
      });

      test(
        'Lx.batchAsync inside Lx.batch (flushes global batch on completion)',
        () async {
          final a = 0.lx; // Updated in sync batch
          final b = 0.lx; // Updated in async batch
          int aCount = 0;
          int bCount = 0;
          a.addListener(() => aCount++);
          b.addListener(() => bCount++);

          final future = Lx.batch(() {
            a.value = 1;
            // Return the future so we can await it outside
            return Lx.batchAsync(() async {
              await Future.delayed(Duration.zero);
              b.value = 1;
            });
          });

          expect(
            aCount,
            1,
            reason: 'The synchronous batch ends before the await',
          );
          expect(bCount, 0);

          await future;
          // Async completion flushes only its own pending source.

          expect(bCount, 1, reason: 'Async batch should flush its own set');
          expect(
            aCount,
            1,
            reason:
                'Async completion must not re-notify the synchronous source',
          );
        },
      );
    });
  });

  group('levit reactive batch logic', () {
    test('LevitReactiveBatch logic', () {
      final batch = LevitReactiveBatch([]);
      expect(batch.isEmpty, true);
      expect(batch.isNotEmpty, false);
      expect(batch.length, 0);
      expect(batch.toString(), contains('Batch of 0 changes'));
      expect(batch.valueType, LevitReactiveBatch);
      expect(batch.stackTrace, null);
      expect(batch.restore, null);
      batch.stopPropagation();
      expect(batch.isPropagationStopped, true);
    });
  });

  group('levit reactive batch properties', () {
    test('LevitReactiveBatch properties', () {
      final composite = LevitReactiveBatch([]);

      expect((composite as dynamic).oldValue, isNull);
      expect((composite as dynamic).newValue, isNull);
      expect(composite.stackTrace, isNull);
      expect(composite.restore, isNull);
      expect(composite.toString(), contains('Batch'));
    });

    test('LevitReactiveBatch.fromChanges remains source-compatible', () {
      final batch = LevitReactiveBatch([]);

      expect(batch.entries, isEmpty);
      expect(batch.changes, isEmpty);
      expect(batch.reactiveVariables, isEmpty);
    });
  });

  group('levit reactive batch stop propagation', () {
    test('LevitReactiveBatch stopPropagation', () {
      final composite = LevitReactiveBatch([]);

      expect(composite.isPropagationStopped, isFalse);

      composite.stopPropagation();
      expect(composite.isPropagationStopped, isTrue);
    });
  });

  group('lx batch exception handling', () {
    test('Lx.runBatch resets isBatching on exception', () {
      expect(Lx.isBatching, isFalse);
      try {
        Lx.batch(() {
          expect(Lx.isBatching, isTrue);
          throw Exception('Batch failure');
        });
      } catch (_) {}
      expect(Lx.isBatching, isFalse);
    });
  });

  group('single listener error batch', () {
    test('Single listener error via batch', () {
      final middleware = ErrorMiddleware();
      LevitReactiveMiddleware.add(middleware);

      final rx = 0.lx;
      rx.addListener(() {
        throw 'SingleListenerError';
      });

      Lx.batch(() {
        rx.value = 1;
      });

      expect(middleware.lastError, 'SingleListenerError');
      LevitReactiveMiddleware.clear();
    });
  });
}
