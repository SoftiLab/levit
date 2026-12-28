import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

class ConcreteAsyncComputed extends LxAsyncComputed<int> {
  ConcreteAsyncComputed() : super(() async => 0);
  @override
  LxStatus<int> get value => LxSuccess(0);
  @override
  Stream<LxStatus<int>> get stream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class DepGraphCapture extends LevitReactiveMiddleware {
  LxReactive? capturedComputed;
  List<LxReactive>? capturedDeps;
  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => (
        computed,
        dependencies,
      ) {
        capturedComputed = computed;
        capturedDeps = dependencies;
      };
}

final class _ThrowingSetMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (_, __, ___) => (_) {
        throw StateError('middleware rejected set');
      };
}

void main() {
  group('async computed admission', () {
    for (final concurrency in LxAsyncConcurrency.values) {
      test('one batch over two inputs starts one ${concurrency.name} run',
          () async {
        final page = 1.lx;
        final size = 10.lx;
        final requests = <String>[];
        final results = LxAsyncComputed(() async {
          final request = '${page.value}/${size.value}';
          requests.add(request);
          return request;
        }, concurrency: concurrency);
        results.addListener(() {});
        await settle();
        requests.clear();

        Lx.batch(() {
          page.value = 2;
          size.value = 20;
        });
        expect(requests, ['2/20']);
        expect(await results.wait, '2/20');

        await Lx.batchAsync(() async {
          page.value = 3;
          await settle();
          size.value = 30;
        });
        expect(await results.wait, '3/30');
        expect(requests, ['2/20', '3/30']);
        await results.dispose();
      });
    }

    test('two derived inputs of one source start one run', () async {
      final id = 1.lx;
      final user = LxComputed(() => 'user ${id.value}');
      final team = LxComputed(() => 'team ${id.value}');
      var runs = 0;
      final page = LxAsyncComputed(() async {
        runs++;
        return '${user.value} ${team.value}';
      });
      page.addListener(() {});
      await settle();
      runs = 0;

      id.value = 2;

      expect(await page.wait, 'user 2 team 2');
      expect(runs, 1);
      await page.dispose();
    });

    test('a value listener still hears a status queued with a rerun', () async {
      final a = 1.lx;
      final b = 1.lx;
      final sum = LxAsyncComputed(
        () async => a.value + b.value,
        emitWaitingOnRecompute: true,
      );
      final statuses = <LxStatus<int>>[];
      sum.addListener(() => statuses.add(sum.status));
      await settle();
      statuses.clear();

      Lx.batch(() {
        sum.refresh();
        a.value = 2;
        b.value = 2;
      });
      await settle();

      expect(statuses.first, isA<LxWaiting<int>>());
      expect(statuses.last, isA<LxSuccess<int>>());
      expect(sum.status.valueOrNull, 4);
      await sum.dispose();
    });

    test('reattaching after an abandoned run starts a new exclusive run',
        () async {
      final gates = <Completer<int>>[];
      final result = LxAsyncComputed(() {
        gates.add(Completer<int>());
        return gates.last.future;
      }, concurrency: LxAsyncConcurrency.exhaustLatest);
      void listener() {}

      result.addListener(listener);
      result.removeListener(listener);
      result.addListener(listener);
      expect(gates, hasLength(2));

      result.refresh();
      expect(gates, hasLength(2), reason: 'the new run is still exclusive');
      // The abandoned run settling late must not admit the queued one.
      gates[0].complete(1);
      await settle();
      expect(gates, hasLength(2));
      expect(result.status, isA<LxWaiting<int>>());

      gates[1].complete(2);
      await settle();
      expect(gates, hasLength(3));
      gates[2].complete(3);
      expect(await result.wait, 3);
      await result.dispose();
    });
  });

  group('async computed wait', () {
    group('LxAsyncComputed.wait', () {
      test('activates inactive computed and resolves once settled', () async {
        final source = 2.lx;
        final computed = LxComputed.async(() async {
          final v = source.value;
          await Future<void>.delayed(Duration.zero);
          return v * 10;
        });

        expect(computed.hasListener, isFalse);
        final result = await computed.wait;
        expect(result, 20);
        expect(computed.hasListener, isFalse);

        await computed.dispose();
        await source.dispose();
      });

      test('returns current settled value immediately while active', () async {
        final source = 1.lx;
        var runs = 0;
        final computed = LxComputed.async(() async {
          runs++;
          final v = source.value;
          await Future<void>.delayed(Duration.zero);
          return 'v$v';
        });

        void listener() {}
        computed.addListener(listener);

        expect(await computed.wait, 'v1');
        expect(await computed.wait, 'v1');
        expect(runs, 1);

        source.value = 2;
        expect(await computed.wait, 'v2');
        expect(runs, 2);

        computed.removeListener(listener);
        await computed.dispose();
        await source.dispose();
      });

      test('resolves to latest result across rapid invalidations', () async {
        final source = 0.lx;
        final gates = <int, Completer<String>>{};
        final computed = LxComputed.async(() {
          final v = source.value;
          return (gates[v] ??= Completer<String>()).future;
        });

        void listener() {}
        computed.addListener(listener);

        final pending = computed.wait;
        source.value = 1;
        source.value = 2;

        gates[0]!.complete('stale-0');
        gates[1]!.complete('stale-1');
        gates[2]!.complete('fresh-2');

        expect(await pending, 'fresh-2');

        computed.removeListener(listener);
        await computed.dispose();
        await source.dispose();
      });

      test(
        'waits for trailing exhaustLatest execution before settling',
        () async {
          final source = 0.lx;
          final firstGate = Completer<String>();
          final trailingGate = Completer<String>();
          var calls = 0;

          final computed = LxComputed.async(() {
            calls++;
            return source.value == 0 ? firstGate.future : trailingGate.future;
          }, concurrency: LxAsyncConcurrency.exhaustLatest);

          void listener() {}
          computed.addListener(listener);

          final pending = computed.wait;
          source.value = 1;
          firstGate.complete('first');
          await Future<void>.delayed(Duration.zero);
          trailingGate.complete('trailing');

          expect(await pending, 'trailing');
          expect(calls, 2);

          computed.removeListener(listener);
          await computed.dispose();
          await source.dispose();
        },
      );

      test('propagates synchronous and asynchronous errors', () async {
        final mode = 0.lx;
        final computed = LxComputed.async<int>(() {
          if (mode.value == 0) throw StateError('sync boom');
          return Future<int>.error(ArgumentError('async boom'));
        });

        void listener() {}
        computed.addListener(listener);

        await expectLater(computed.wait, throwsA(isA<StateError>()));
        // Settled error is re-surfaced on subsequent wait calls.
        await expectLater(computed.wait, throwsA(isA<StateError>()));

        mode.value = 1;
        await expectLater(computed.wait, throwsA(isA<ArgumentError>()));

        computed.removeListener(listener);
        await computed.dispose();
        await mode.dispose();
      });

      test(
        'fails pending waiters with LxCancelledException on close or deactivation',
        () async {
          final gate = Completer<int>();
          final computed = LxComputed.async(() => gate.future);

          void listener() {}
          computed.addListener(listener);

          final deactivatedWait = computed.wait;
          computed.removeListener(listener);
          await expectLater(
            deactivatedWait,
            throwsA(isA<LxCancelledException>()),
          );

          computed.addListener(listener);
          final closedWait = computed.wait;
          final closeFuture = computed.dispose();
          await expectLater(closedWait, throwsA(isA<LxCancelledException>()));
          await expectLater(
              computed.wait, throwsA(isA<LxCancelledException>()));

          gate.complete(1);
          await closeFuture;
        },
      );

      test('returns final settled value when waited after close', () async {
        final computed = LxComputed.async(() async => 42);
        expect(await computed.wait, 42);
        await computed.dispose();
        expect(await computed.wait, 42);
      });
    });
  });

  group('lx async computed constructor', () {
    test('LxAsyncComputed constructor', () {
      final computed = ConcreteAsyncComputed();
      expect(computed, isA<LxAsyncComputed>());
    });
  });

  group('lx async computed graph change', () {
    test('Async Computed triggers onDependencyGraphChange', () async {
      final capture = DepGraphCapture();
      Lx.addMiddleware(capture);
      addTearDown(() => Lx.removeMiddleware(capture));

      final count = 20.lx;
      final completer = Completer<int>();

      final asyncComp = LxComputed.async(() async {
        return await completer.future + count.value;
      });

      void listener() {}
      asyncComp.addListener(listener);

      expect(asyncComp.value, isA<LxWaiting>());
      completer.complete(5);
      await Future.delayed(Duration.zero);

      expect(asyncComp.value, isA<LxSuccess>());
      expect(asyncComp.value.valueOrNull, 25);
      expect(capture.capturedComputed, equals(asyncComp));
      expect(capture.capturedDeps, contains(count));

      asyncComp.removeListener(listener);
    });
  });

  group('lx async computed static deps error', () {
    test('LxAsyncComputed staticDeps async error', () async {
      final c1 = LxAsyncComputed(() async {
        throw 'async_error';
      }, staticDeps: true);
      final terminalStatus = await c1.stream.firstWhere(
        (s) => s is LxSuccess || s is LxError,
      );
      expect(terminalStatus.hasError, true);
      expect((terminalStatus as LxError).error, 'async_error');
    });
  });

  group('lx async computed static deps sync error', () {
    test('LxAsyncComputed staticDeps sync error on first run (Active)',
        () async {
      final a = 1.lx;
      final c = LxAsyncComputed<int>(() {
        if (a.value == 1) throw 'SyncError';
        return Future.value(a.value);
      }, staticDeps: true);

      c.addListener(() {});
      await Future.delayed(Duration(milliseconds: 10));

      expect(c.value, isA<LxError>());
      a.value = 10;
      await Future.delayed(Duration(milliseconds: 10));
    });
  });

  group('lx async computed static deps', () {
    test('LxAsyncComputed staticDeps async success', () async {
      final v1 = LxVar(1);
      final c1 = LxAsyncComputed(() async => v1.value + 20, staticDeps: true);
      expect(
          (await c1.stream.firstWhere((s) => s is LxSuccess<int>)).valueOrNull,
          21);
      v1.value = 2;
      expect(
          (await c1.stream.firstWhere((s) => s is LxSuccess<int>)).valueOrNull,
          22);
    });

    test(
      'active static async computed values update when their dependency changes',
      () async {
        final v = 0.lx;
        final c = LxComputed.async(() async {
          return v.value + 1;
        }, staticDeps: true);
        c.addListener(() {});
        expect(await c.wait, 1);
        v.value = 10;
        await Future.delayed(Duration(milliseconds: 10));
        expect(await c.wait, 11);
      },
    );
  });

  group('lx computed async zone behavior', () {
    group('Async computed zone callback execution', () {
      test(
        'runBinary returns the result of a binary callback in an async computation',
        () async {
          final completer = Completer<int>();

          final computed = LxComputed.async<int>(() async {
            final zone = Zone.current;
            try {
              // Exercise runBinary
              final result = zone.runBinary(
                (int x, int y) {
                  return x + y;
                },
                10,
                20,
              );
              completer.complete(result);
              return result;
            } catch (e, s) {
              completer.completeError(e, s);
              rethrow;
            }
          }, initial: 0);

          // Trigger computation by adding a listener (makes it active)
          void listener() {}
          computed.addListener(listener);

          final result = await completer.future.timeout(Duration(seconds: 1));
          expect(result, 30);

          computed.removeListener(listener);

          // Allow the computed to settle
          await Future.delayed(Duration(milliseconds: 10));
          if (computed.status is LxError) {
            fail('Computed failed with: ${(computed.status as LxError).error}');
          }
        },
      );

      test(
        'registered binary callbacks execute inside an async computation',
        () async {
          final completer = Completer<int>();

          final computed = LxComputed.async<int>(() async {
            final zone = Zone.current;
            try {
              // Exercise registerBinaryCallback
              final cb = zone.registerBinaryCallback((int x, int y) {
                return x + y;
              });
              final result = cb(100, 200);
              completer.complete(result);
              return result;
            } catch (e, s) {
              completer.completeError(e, s);
              rethrow;
            }
          }, initial: 0);

          // Trigger computation
          void listener() {}
          computed.addListener(listener);

          final result = await completer.future.timeout(Duration(seconds: 1));
          expect(result, 300);

          computed.removeListener(listener);

          await Future.delayed(Duration(milliseconds: 10));
          if (computed.status is LxError) {
            fail('Computed failed with: ${(computed.status as LxError).error}');
          }
        },
      );
    });
  });

  group('repro async zone', () {
    test(
      'LxComputed.async tracks dependencies after await with Zone support',
      () async {
        final preAwaitDependency = 0.lx;
        final postAwaitDependency = 0.lx;

        final computed = LxComputed.async(() async {
          // Access pre-await dependency
          final pre = preAwaitDependency.value;

          // Async gap
          await Future.delayed(Duration.zero);

          // Access post-await dependency
          final post = postAwaitDependency.value;

          return pre + post;
        });

        // Activate the computed signal by adding a listener
        computed.addListener(() {});

        // Wait for initial computation
        await Future.delayed(Duration(milliseconds: 50));
        expect(computed.value, isA<LxSuccess<int>>());
        expect(computed.requireValue, 0);

        // 1. Updating pre-await dependency SHOULD trigger recompute
        preAwaitDependency.value = 1;
        await Future.delayed(Duration(milliseconds: 50));
        expect(
          computed.requireValue,
          1,
          reason: "Should track pre-await dependency",
        );

        // 2. Updating post-await dependency SHOULD ALSO trigger recompute now
        postAwaitDependency.value = 1;
        await Future.delayed(Duration(milliseconds: 50));

        // Value should be 1 + 1 = 2
        expect(
          computed.requireValue,
          2,
          reason: "Should track post-await dependency",
        );
      },
    );
  });

  group('static async computed', () {
    group('Static LxAsyncComputed', () {
      test('Initialization tracks dependencies correctly', () async {
        final a = 10.lx;
        final c = LxAsyncComputed(() async => a.value * 2, staticDeps: true);

        // Must listen to activate
        c.addListener(() {});

        // Value is computed asynchronously
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 20);

        // Update dependency
        a.value = 5;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 10);
      });

      test('staticDeps creates static async computed', () async {
        final a = 10.lx;

        // Async function
        final c = LxComputed.async(() async => a.value * 2, staticDeps: true);
        c.addListener(() {});

        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 20);

        a.value = 5;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 10);
      });

      test('STATIC nature: ignores new dependencies in branch switch',
          () async {
        final switchVar = true.lx;
        final a = 10.lx;
        final b = 20.lx;

        final c = LxAsyncComputed(() async {
          if (switchVar.value) {
            return a.value;
          } else {
            return b.value;
          }
        }, staticDeps: true);

        // Keep it alive
        c.addListener(() {});

        // Run 1: switch=true -> deps: [switchVar, a]
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 10);

        // Update 'a' -> should update
        a.value = 15;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 15);

        // Switch branch -> recomputes, returns b.value
        switchVar.value = false;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 20);

        // CRITICAL: Update 'b' -> should NOT update (static graph locked to [switchVar, a])
        b.value = 999;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 20);

        // Update 'a' -> triggers recompute (even though unused in current branch)
        // Recompute sees switch=false, returns b.value (999)
        a.value = 0;
        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 999);
      });

      test('STATIC nature: skips cleanup overhead', () async {
        // Ideally we'd test internal state, but behaviorally:
        // If cleanup was skipped, old subscriptions persist.
        // This matches the "ignores new deps" test essentially.

        // Just verify simple stable update works repeatedly
        final a = 1.lx;
        final c = LxAsyncComputed(() async => a.value, staticDeps: true);
        c.addListener(() {});

        await Future.delayed(Duration.zero);
        expect(c.value.lastValue, 1);

        for (int i = 0; i < 5; i++) {
          a.value++;
          await Future.delayed(Duration.zero);
          expect(c.value.lastValue, 1 + i + 1);
        }
      });
    });
  });

  group('computed cache and async error teardown', () {
    test(
      'inactive LxComputed invalidates pull cache after an active computed dependency deactivates',
      () async {
        final source = 1.lx;
        final middle = LxComputed(() => source.value * 10);
        void noop() {}
        middle.addListener(noop);

        final outer = LxComputed(() => middle.value + 1);
        expect(outer.value, 11);

        middle.removeListener(noop);
        source.value = 2;

        expect(outer.value, 21);
        outer.addListener(noop);
        expect(outer.value, 21);

        outer.removeListener(noop);
        await outer.dispose();
        await middle.dispose();
        await source.dispose();
      },
    );

    test(
      'LxAsyncComputed settles waiters and releases exhaustLatest when listeners throw on sync or async error',
      () async {
        final trigger = 0.lx;
        var failSync = false;
        var failAsync = false;
        final computed = LxComputed.async<int>(
          () {
            final current = trigger.value;
            if (failSync) throw StateError('sync fail');
            if (failAsync) return Future<int>.error(StateError('async fail'));
            return Future<int>.value(current * 2);
          },
          concurrency: LxAsyncConcurrency.exhaustLatest,
        );

        var throwInListener = false;
        computed.addListener(() {
          if (throwInListener) throw StateError('listener boom');
        });
        expect(await computed.wait, 0);

        // Sync error with throwing listener must not wedge exhaustLatest.
        throwInListener = true;
        failSync = true;
        expect(() {
          trigger.value = 1;
        }, throwsStateError);

        throwInListener = false;
        failSync = false;
        trigger.value = 2;
        expect(await computed.wait, 4);

        // Async error with throwing listener still settles waiters.
        throwInListener = true;
        failAsync = true;
        final reported = <Object>[];
        void write(int value) => runZonedGuarded(
            () => trigger.value = value, (error, _) => reported.add(error));
        write(3);
        await expectLater(computed.wait, throwsStateError);

        failAsync = false;
        write(4);
        expect(await computed.wait, 8);
        await Future<void>.delayed(Duration.zero);

        expect(reported, [isStateError, isStateError]);
        await computed.dispose();
        await trigger.dispose();
      },
    );

    test(
      'LxAsyncComputed cancels active LxExecutionContext on deactivation and releases exhaustLatest',
      () async {
        final trigger = 0.lx;
        final cancelledSeen = Completer<void>();
        final releaseFirst = Completer<int>();
        var runCount = 0;

        final computed = LxComputed.async<int>(
          () async {
            final current = trigger.value;
            runCount++;
            final ctx = LxExecutionContext.current;
            if (ctx == null) fail('Expected active execution context');
            if (runCount == 1) {
              unawaited(ctx.cancelled.then((_) {
                if (!cancelledSeen.isCompleted) cancelledSeen.complete();
              }));
              return releaseFirst.future;
            }
            return current + 10;
          },
          concurrency: LxAsyncConcurrency.exhaustLatest,
        );

        void listener() {}
        computed.addListener(listener);
        expect(runCount, 1);

        computed.removeListener(listener);
        await cancelledSeen.future;
        releaseFirst.complete(1);
        await Future<void>.delayed(Duration.zero);

        trigger.value = 5;
        expect(await computed.wait, 15);

        await computed.dispose();
        await trigger.dispose();
      },
    );

    test(
      'LxAsyncComputed.wait removes keepAlive listener when activation throws synchronously',
      () async {
        final mw = _ThrowingSetMiddleware();
        Lx.addMiddleware(mw);
        addTearDown(() => Lx.removeMiddleware(mw));

        final computed = LxComputed.async<int>(
          () async => 1,
          initial: 0,
          emitWaitingOnRecompute: true,
        );
        expect(() => computed.wait, throwsStateError);
        expect(computed.hasListener, isFalse);
        await computed.dispose();
      },
    );

    test(
      'LxStream.valueStream binds lazily only when listened to and guards stale emissions on restart',
      () async {
        var listenCount = 0;
        final c1 = StreamController<int>(onListen: () => listenCount++);
        final c2 = StreamController<int>();

        final s = LxStream<int>.defer(() => c1.stream);
        final raw = s.valueStream;
        expect(listenCount, 0);

        final emitted = <int>[];
        s.addListener(() {
          if (s.status case LxSuccess<int>(:final value) when value == 1) {
            s.restart(c2.stream);
          }
        });

        final sub = raw.listen(emitted.add);
        expect(listenCount, 1);

        c1.add(1);
        await Future<void>.delayed(Duration.zero);
        expect(emitted, isEmpty);

        c2.add(2);
        await Future<void>.delayed(Duration.zero);
        expect(emitted, [2]);

        await sub.cancel();
        await s.dispose();
        await c1.close();
        await c2.close();
      },
    );

    test(
      'LxFuture.restart with the same Future instance delivers only the latest epoch',
      () async {
        final completer = Completer<int>();
        final lxFuture = LxFuture<int>(completer.future);
        var successEvents = 0;
        lxFuture.addListener(() {
          if (lxFuture.status is LxSuccess<int>) successEvents++;
        });

        lxFuture.restart(completer.future);
        completer.complete(7);
        await Future<void>.delayed(Duration.zero);

        expect(successEvents, 1);
        await lxFuture.dispose();
      },
    );

    test(
      'LxWorker ignores LxCancelledException in sync onProcessingError and handles deep sync exhaustLatest iteratively',
      () async {
        final source = 0.lx;
        final errors = <Object>[];
        final worker = LxWorker<int>.withContext(
          source,
          (value, ctx) {
            if (value == -1) throw const LxCancelledException();
            if (value > 0 && value < 300) {
              source.value = value + 1;
            }
          },
          concurrency: LxAsyncConcurrency.exhaustLatest,
          onProcessingError: (e, _) => errors.add(e),
        );

        source.value = -1;
        expect(errors, isEmpty);

        source.value = 1;
        expect(source.value, 300);

        await worker.dispose();
        await source.dispose();
      },
    );
  });
}
