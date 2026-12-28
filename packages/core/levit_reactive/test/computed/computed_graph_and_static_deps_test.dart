import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

// Use a subclass to access the protected member maybeNotifyGraphChange
class TestComputed extends LxComputed<int> {
  TestComputed() : super(() => 0);

  void triggerGraphChangeWithList() {
    // Calling the protected method with a List to hit the fast-path in _ComputedBase
    maybeNotifyGraphChange([0.lx]);
  }
}

class _MockMiddleware extends LevitReactiveMiddleware {
  bool removeListenerCalled = false;
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening =>
      (r, c) => removeListenerCalled = true;
}

Future<void> pump() => Future.delayed(Duration.zero);

/// Test middleware to capture dependency graph changes
class DepGraphCapture extends LevitReactiveMiddleware {
  LxReactive? lastTarget;
  bool? sensitiveAtNotification;
  List<LxReactive>? lastReactives;

  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => (
        computed,
        dependencies,
      ) {
        lastTarget = computed;
        sensitiveAtNotification = computed.isSensitive;
        lastReactives = dependencies;
      };
}

class DepGraphCapture14 extends LevitReactiveMiddleware {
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

class _MockObserver implements LevitReactiveObserver {
  final sources = <LevitReactiveNotifier>[];
  @override
  void addNotifier(LevitReactiveNotifier notifier) => sources.add(notifier);
  @override
  void addReactive(LxReactive reactive) {}
}

class _OverrideObserver extends _MockObserver
    implements LevitReactiveReadResolver {
  _OverrideObserver(this.original, this.replacement);

  final LxReactive original;
  final LxReactive replacement;
  final graph = <LxReactive>[];

  @override
  LxReactive resolveReactiveRead(LxReactive reactive) =>
      identical(reactive, original) ? replacement : reactive;

  @override
  void addReactive(LxReactive reactive) => graph.add(reactive);
}

class _ThrowingListenerMiddleware extends LevitReactiveMiddleware {
  bool throwOnStart = false;
  bool throwOnStop = false;

  @override
  void Function(LxReactive reactive, LxListenerContext? context)?
      get startedListening => (reactive, context) {
            if (throwOnStart) throw StateError('start-hook-failed');
          };

  @override
  void Function(LxReactive reactive, LxListenerContext? context)?
      get stoppedListening => (reactive, context) {
            if (throwOnStop) throw StateError('stop-hook-failed');
          };
}

void main() {
  test(
      'graph capture redacts a newly sensitive inactive result before reporting it',
      () {
    final signedIn = false.lx;
    final token = LxVar('private', isSensitive: true);
    final label = LxComputed(() => signedIn() ? token() : 'guest');
    final monitor = DepGraphCapture();
    Lx.addMiddleware(monitor);
    addTearDown(() => Lx.removeMiddleware(monitor));
    signedIn.value = true;
    expect(label.toString(), 'LxComputed(***)');
    expect(monitor.lastTarget, same(label));
    expect(monitor.sensitiveAtNotification, isTrue);
    expect(label.isSensitive, isTrue);
  });

  test('a direct observer receives the sources while the result stays redacted',
      () {
    final signedIn = false.lx;
    final token = LxVar('private', isSensitive: true);
    final label = LxComputed(() => signedIn() ? token() : 'guest');
    signedIn.value = true;
    final observer = _MockObserver();
    final previous = LxSpi.proxy;
    LxSpi.proxy = observer;
    try {
      expect(label.toString(), 'LxComputed(***)');
      expect(LxSpi.proxy, same(observer));
      expect(observer.sources, containsAll([signedIn, token]));
    } finally {
      LxSpi.proxy = previous;
    }
  });

  test('direct reads inherit sensitivity from the resolved source', () {
    final original = 'public'.lx;
    final token = LxVar('private', isSensitive: true);
    final label = LxComputed(() => original());
    final observer = _OverrideObserver(original, token);
    final monitor = DepGraphCapture();
    Lx.addMiddleware(monitor);
    addTearDown(() => Lx.removeMiddleware(monitor));
    final previous = LxSpi.proxy;
    LxSpi.proxy = observer;
    try {
      expect(label(), 'private');
      expect(label.isSensitive, isTrue);
      expect(observer.graph, contains(token));
      expect(observer.sources, isNot(contains(original)));
    } finally {
      LxSpi.proxy = previous;
    }
  });

  test(
      'a disposed computation still protects late reads by another computation',
      () async {
    final enabled = false.lx;
    final secret = LxVar('private', isSensitive: true);
    final inner = LxComputed(() => enabled() ? secret() : 'guest');
    await inner.dispose();
    enabled.value = true;
    final outer = LxComputed(() => inner());
    expect(outer(), 'private');
    expect(inner.isSensitive, isTrue);
    expect(outer.isSensitive, isTrue);
    await outer.dispose();
  });

  test('frequent changes do not bypass sensitivity inheritance', () {
    final index = 0.lx;
    final secret = LxVar('private', isSensitive: true);
    final label = LxComputed(() => index() == 6 ? secret() : '${index()}');
    for (var i = 1; i <= 6; i++) {
      index.value = i;
      expect(label(), i == 6 ? 'private' : '$i');
    }
    expect(label.isSensitive, isTrue);
  });

  group('computed batch', () {
    test('Computed updates inside batch', () {
      final count = LxVar(0);
      final doubled = LxComputed(() => count.value * 2);

      // Initial value
      expect(doubled.value, 0);

      // Update inside batch
      Lx.batch(() {
        count.value++; // 1
        // Computed is marked dirty but not recomputed yet ideally?
        // Wait, inside batch, notifications are deferred.
        // But accessing .value might trigger recomputation if dirty?
        // The code path we want is _onDependencyChanged -> Lx.isBatching -> notify()

        // Let's ensure doubled is observing count.
        // Doubled already observed count on initial read.
      });

      // After batch, it should be updated
      expect(doubled.value, 2);
    });
  });

  group('computed graph notification', () {
    test('LxComputed handles List in graph change notification', () {
      final computed = TestComputed();
      computed.triggerGraphChangeWithList();
    });
  });

  group('cleanup subscriptions middleware', () {
    test('cleanupSubscriptions notifies middleware on removeListener', () {
      final middleware = _MockMiddleware();
      LevitReactiveMiddleware.add(middleware);
      addTearDown(() => LevitReactiveMiddleware.remove(middleware));

      final s = 0.lx;
      final enable = true.lx;
      final c = LxComputed(() => enable.value ? s.value : -1);

      final sub = c.listen((_) {});
      middleware.removeListenerCalled = false;
      enable.value = false;

      expect(middleware.removeListenerCalled, isTrue);
      sub.dispose();
    });
  });

  group('cleanup subscriptions no middleware', () {
    test('cleanupSubscriptions runs without middleware', () {
      final s = 0.lx;
      final c = LxComputed(() => s.value * 2);
      final sub = c.listen((_) {});
      s.value = 1;
      sub.dispose();
      expect(c.hasListener, isFalse);
    });
  });

  group('computed deferred', () {
    group('LxComputed.deferred', () {
      test('converts sync computation to async status-wrapped flow', () async {
        final count = 0.lx;
        final deferred = LxComputed.deferred(() => count.value * 2);
        final sub = deferred.stream.listen((_) {});

        expect(deferred.value, isA<LxWaiting<int>>());

        // Wait for execution
        await pump();
        expect(deferred.value, isA<LxSuccess<int>>());
        expect(deferred.value.lastValue, 0);

        count.value = 10;
        await pump();
        expect(deferred.value.lastValue, 20);

        await sub.cancel();
      });

      test('handles errors by wrapping in LxError', () async {
        final shouldFail = false.lx;
        final deferred = LxComputed.deferred(() {
          if (shouldFail.value) throw Exception('sync error');
          return 'ok';
        });
        final sub = deferred.stream.listen((_) {});

        await pump();
        expect(deferred.value, isA<LxSuccess<String>>());

        shouldFail.value = true;
        await pump();
        expect(deferred.value, isA<LxError<String>>());
        expect(
          (deferred.value as LxError).error.toString(),
          contains('sync error'),
        );

        await sub.cancel();
      });

      test('enters waiting when a dependency changes and waiting is enabled',
          () async {
        final count = 0.lx;
        final deferred = LxComputed.deferred(
          () => count.value * 2,
          emitWaitingOnRecompute: true,
        );
        final sub = deferred.stream.listen((_) {});

        expect(deferred.value, isA<LxWaiting<int>>());

        await pump();
        expect(deferred.value, isA<LxSuccess<int>>());

        count.value = 5;
        expect(deferred.value, isA<LxWaiting<int>>());

        await pump();
        expect(deferred.value, isA<LxSuccess<int>>());
        expect(deferred.value.lastValue, 10);

        await sub.cancel();
      });
    });
  });

  group('computed edge', () {
    group('LxComputed Manual Listeners', () {
      test('Manual addListener/removeListener manages lifecycle', () {
        final count = 0.lx;
        final computed = LxComputed(() => count.value * 2);

        int listenerCallCount = 0;
        int listener() => listenerCallCount++;

        // 1. Add listener
        computed.addListener(listener);
        expect(computed.hasListener, isTrue);
        // Adding listener triggers onActive -> _isDirty=true.

        // 2. Update dependency
        count.value = 5;
        // Triggers listener immediately (sync) or microtask?
        // Lx notifies sync.
        expect(listenerCallCount, 1);
        expect(computed.value, 10);

        // 3. Remove listener
        computed.removeListener(listener);
        // removal might be effective immediately
        expect(computed.hasListener, isFalse);

        // Force checking inactive state implicitly by re-adding and ensuring it re-activates
        computed.addListener(listener);
        expect(computed.hasListener, isTrue);
        // Clean up to hit onInactive again
        computed.removeListener(listener);
        // 4. Update dependency (should not trigger computation or listener)
        count.value = 10;
        expect(listenerCallCount, 1); // No change

        // 5. Read value (pull-based now, because inactive)
        expect(computed.value, 20); // Computed on demand
      });
    });
  });

  group('computed features', () {
    group('LxComputed (Sync/Memo)', () {
      test('only notifies when value actually changes', () async {
        final source = 0.lx;
        var computeCount = 0;

        final memo = LxComputed(() {
          computeCount++;
          // Return same value for even numbers
          return source.value ~/ 2;
        });

        // Add listener to activate reactive tracking
        memo.stream.listen((_) {});
        await Future.microtask(() {});

        expect(memo.value, 0);
        final initialCount = computeCount;

        // Change 0 -> 1, result stays 0
        source.value = 1;
        await Future.delayed(Duration(milliseconds: 10));
        // Access value to trigger lazy recomputation
        expect(memo.value, 0);
        expect(computeCount, greaterThan(initialCount));

        // Change 1 -> 2, result becomes 1
        source.value = 2;
        await Future.delayed(Duration(milliseconds: 10));
        expect(memo.value, 1);
      });

      test('uses custom equality function', () async {
        final source = [1, 2, 3].lx;
        var valueChanges = <List<int>>[];

        final memo = LxComputed(
          () => source.value.toList(),
          equals: (a, b) =>
              a.length == b.length &&
              a.asMap().entries.every((e) => b[e.key] == e.value),
        );

        // Collect successful values
        memo.stream.listen((v) {
          // v is List<int>
          valueChanges.add(v);
          // Also check .value prop
          expect(memo.value, v);
        });
        await Future.delayed(Duration(milliseconds: 20)); // Let listener attach
        valueChanges.clear(); // Reset after initial notification

        // Same content, different list instance - memo suppresses duplicate due to equality
        source.value = [1, 2, 3];
        await Future.delayed(Duration(milliseconds: 20));
        // With lazy evaluation, _markDirty() is called, but memo's equality check
        // should suppress notification of the same value
        final countAfterSame = valueChanges.length;

        // Different content - this should appear in valueChanges
        source.value = [1, 2, 3, 4];
        await Future.delayed(Duration(milliseconds: 20));
        expect(valueChanges.length, greaterThan(countAfterSame));
        expect(valueChanges.last, [1, 2, 3, 4]);
      });

      test('close cancels subscriptions', () async {
        final source = 0.lx;
        var computeCount = 0;

        final memo = LxComputed(() {
          computeCount++;
          return source.value;
        });

        // Add listener to activate
        memo.stream.listen((_) {});
        await Future.microtask(() {});
        final initialCount = computeCount;

        memo.dispose();

        source.value = 1;
        await Future.microtask(() {});
        expect(computeCount, initialCount); // No recompute after close
      });

      test('toString shows value', () {
        final memo = LxComputed(() => 42);
        expect(memo.toString(), contains('LxComputed'));
        expect(memo.toString(), contains('42'));
      });

      test('adds and removes listeners', () {
        final memo = LxComputed(() => 42);
        void listener() {}

        memo.addListener(listener);
        memo.removeListener(listener);
      });
    });

    group('LxComputed.async factory', () {
      test('creates LxAsyncComputed', () async {
        final id = 1.lx;
        final computed = LxComputed.async(() async {
          return id.value * 2;
        });

        // Add listener to activate
        computed.stream.listen((_) {});
        await Future.delayed(Duration(milliseconds: 50));
        expect(computed.valueOrNull, 2);
      });
    });

    test('reconciles stream dependencies (removing unused)', () async {
      final useA = true.lx;
      final sourceA = 10.lx;
      final sourceB = 20.lx;

      // Force stream creation on sourceA so it is tracked as a stream dependency
      final subA = sourceA.stream.listen((_) {});

      // Computed depends on A or B
      final computed = LxComputed(() {
        if (useA.value) {
          return sourceA.value;
        } else {
          return sourceB.value;
        }
      });

      // Activate computed
      final subC = computed.stream.listen((_) {});
      await Future.microtask(() {});
      expect(computed.value, 10);

      // Now switch to B
      useA.value = false;
      await Future.microtask(() {}); // Let useA update propagate

      expect(computed.value, 20);

      // Cleanup
      subA.cancel();
      subC.cancel();
      computed.dispose();
    });
  });

  group('computed glitch', () {
    test('computed chain glitch test (synchronous propagation check)',
        () async {
      const chainLength = 10; // Use smaller chain for test
      const updates = 100;

      final root = 0.lx;
      final chain = <LxComputed<int>>[];

      var currents = LxComputed(() => root.value);
      chain.add(currents);

      for (int i = 1; i < chainLength; i++) {
        final prev = currents;
        currents = LxComputed(() => prev.value + 1);
        chain.add(currents);
      }

      final endNode = chain.last;
      int listenerCallCount = 0;
      bool glitchDetected = false;
      int lastValue = -1;

      // Use synchronous listener to verify glitch freedom
      void checkGlitch() {
        listenerCallCount++;
        lastValue = endNode.value;
        if (lastValue != root.value + chainLength - 1) {
          glitchDetected = true;
        }
      }

      endNode.addListener(checkGlitch);

      for (int i = 1; i <= updates; i++) {
        root.value = i;
        // Allow any async tasks (though everything should be sync now)
        await Future.delayed(Duration.zero);
      }

      print('Notifications received: $listenerCallCount');
      print('Final value: $lastValue');
      print('Glitch detected: $glitchDetected');

      expect(
        listenerCallCount,
        updates,
        reason: 'Should receive one notification per update (no initial)',
      );
      expect(
        lastValue,
        updates + chainLength - 1,
        reason: 'Final value should be correct',
      );
      expect(glitchDetected, isFalse, reason: 'System should be glitch-free');

      endNode.removeListener(checkGlitch);
    });
  });

  group('computed input subscription order', () {
    group('A computed that publishes a result', () {
      test('already follows the collection it read', () {
        final items = [1, 2, 3].lx;
        final count = LxComputed(() => items.length);
        final label = LxComputed(() => '${count.value} items');
        label.addListener(() {});
        items.add(4);
        count.addListener(() => label.value);

        items.add(5);
        items.add(6);

        expect(count.value, 6);
        expect(label.value, '6 items');
      });

      test('sees a write its listener makes to a new input', () {
        final showDetail = false.lx;
        final detail = 1.lx;
        final shown = LxComputed(() => showDetail.value ? detail.value : 0);
        var adjusted = false;
        shown.addListener(() {
          if (shown.value == 1 && !adjusted) {
            adjusted = true;
            detail.value = 7;
          }
        });

        showDetail.value = true;

        expect(shown.value, 7);
      });
    });

    group('A computed that changes its inputs', () {
      test('keeps following an entry that only its old input observed', () {
        final prices = LxMap<String, int>(initial: {'a': 1});
        final discounted = true.lx;
        final discount = LxComputed(() => prices['a']! - 1);
        void keep() {}
        discount.addListener(keep);
        final shown =
            LxComputed(() => discounted.value ? discount.value : prices['a']!);
        shown.addListener(() => shown.value);
        discount.removeListener(keep);

        discounted.value = false;
        prices['a'] = 50;

        expect(shown.value, 50);
        expect(prices.observedChannelCount, 1);
      });

      test('keeps an entry that an input releases while it computes', () async {
        final prices = LxMap<String, int>(initial: {'a': 1});
        final direct = false.lx;
        final price = LxComputed(() => direct.value ? 0 : prices['a']!);
        void keep() {}
        price.addListener(keep);
        final total = LxComputed(
            () => direct.value ? prices['a']! + price.value : price.value);
        void listener() {}
        total.addListener(listener);
        price.removeListener(keep);

        direct.value = true;
        expect(total.value, 1);
        prices['a'] = 10;
        expect(total.value, 10);

        total.removeListener(listener);
        await Future<void>.delayed(Duration.zero);
        expect(prices.observedChannelCount, 0);
      });

      for (final eager in [false, true]) {
        test('handles an input that changes once observed (eager: $eager)', () {
          late final LxVar<int> source;
          source = LxVar(0, onListen: () => source.value = 5);
          final enabled = false.lx;
          final result =
              LxComputed(() => enabled.value ? source.value : -1, eager: eager);
          final seen = <int>[];
          result.addListener(() => seen.add(result.value));

          enabled.value = true;
          expect(result.value, 5);
          expect(seen.last, 5);
          source.value = 6;
          expect(result.value, 6);
        });
      }

      test('shows an async input that starts because it is observed', () async {
        final enabled = false.lx;
        final user = LxAsyncComputed(() async => 'Ada');
        final state = LxComputed(
            () => enabled.value ? '${user.value.runtimeType}' : 'disabled');
        state.addListener(() {});

        enabled.value = true;

        expect(state.value, 'LxWaiting<String>');
        await user.wait;
        expect(state.value, 'LxSuccess<String>');
      });

      test('stays current when a listener fails', () {
        late final LxVar<int> source;
        source = LxVar(0, onListen: () => source.value = 5);
        final enabled = false.lx;
        final result = LxComputed(() => enabled.value ? source.value : -1);
        result.addListener(() {});
        result.addListener(() {
          if (result.value == 0) throw StateError('listener');
        });

        try {
          enabled.value = true;
        } on StateError {
          // Only the final state matters here.
        }
        expect(result.value, 5);
      });
    });

    test('a computed that drops its last observer follows a later one', () {
      final source = 1.lx;
      late final LxComputed<int> result;
      void observer() {}
      var release = false;
      result = LxComputed(() {
        if (release) result.removeListener(observer);
        return source.value;
      });
      result.addListener(observer);
      release = true;
      source.value = 2;
      // Released while it computed, so this read computes again.
      expect(result.value, 2);

      release = false;
      result.addListener(observer);
      expect(result.value, 2);
      source.value = 3;
      expect(result.value, 3);
    });
  });

  group('computed lifecycle', () {
    group('LxComputed Lifecycle via addListener', () {
      test('addListener activates computed when not already active', () {
        final count = 0.lx;

        // Create sync computed - note: it calculates initial value immediately
        // but is NOT active (no stream listeners, no addListener)
        final computed = LxComputed(() => count.value * 2);

        // Verify initial state
        expect(computed.hasListener, isFalse);
        // _isActive should be false at this point

        bool notified = false;
        void listener() => notified = true;

        // This should trigger line 166: _onActive() because !_isActive is true
        computed.addListener(listener);
        expect(computed.hasListener, isTrue);

        // Verify computation is working
        count.value = 5;
        expect(notified, isTrue);
        expect(computed.value, 10);

        // This should trigger line 173: _onInactive()
        // because after removal, !hasListener && _isActive
        computed.removeListener(listener);
        expect(computed.hasListener, isFalse);

        // Close to clean up
        computed.dispose();
      });

      test('async computed activates via addListener path', () async {
        final count = 0.lx;

        // Create async computed without listening to stream
        final computed = LxComputed.async(() async => count.value * 2);

        expect(computed.hasListener, isFalse);

        void listener() {}

        // This should go through line 166
        computed.addListener(listener);
        expect(computed.hasListener, isTrue);

        // Wait for initial computation
        await Future.delayed(const Duration(milliseconds: 50));

        // This should go through line 173
        computed.removeListener(listener);
        expect(computed.hasListener, isFalse);

        computed.dispose();
      });

      test('multiple addListener calls do not re-activate', () {
        final count = 0.lx;
        final computed = LxComputed(() => count.value * 2);

        void listener1() {}
        void listener2() {}

        // First add activates
        computed.addListener(listener1);
        expect(computed.hasListener, isTrue);

        // Second add should not call _onActive again (already active)
        computed.addListener(listener2);
        expect(computed.hasListener, isTrue);

        // Remove first - still have listener2
        computed.removeListener(listener1);
        expect(computed.hasListener, isTrue);

        // Remove second - now goes inactive
        computed.removeListener(listener2);
        expect(computed.hasListener, isFalse);

        computed.dispose();
      });
    });
  });

  group('dependency graph', () {
    group('LevitReactiveMiddleware.onGraphChange', () {
      test('LxComputed notifies onDependencyGraphChange', () {
        final source = 1.lx;
        final capture = DepGraphCapture();
        Lx.addMiddleware(capture);

        try {
          final computed = LxComputed(() => source.value * 2);

          // Activation triggers recompute which calls _reconcileDependencies
          computed.addListener(() {});

          expect(capture.lastTarget, same(computed));
          expect(capture.lastReactives, contains(source));
        } finally {
          Lx.removeMiddleware(capture);
        }
      });

      test('LxAsyncComputed notifies onDependencyGraphChange', () async {
        final source = 1.lx;
        final capture = DepGraphCapture();
        Lx.addMiddleware(capture);

        try {
          final computed = LxComputed.async(() async => source.value * 2);

          computed.addListener(() {});
          // Wait for async computation to complete and notify
          await Future.delayed(const Duration(milliseconds: 50));

          expect(capture.lastTarget, same(computed));
          expect(capture.lastReactives, contains(source));
        } finally {
          Lx.removeMiddleware(capture);
        }
      });
    });
  });

  group('indirect cycle detection', () {
    test(
        'indirect LxComputed cycle throws StateError instead of stalling or looping',
        () {
      final flag = false.lx;
      final x = 0.lx;
      late LxComputed<int> a;
      late LxComputed<int> b;

      a = LxComputed(() => flag.value ? b.value + x.value : 10);
      b = LxComputed(() => a.value + 1);

      void noop() {}
      a.addListener(noop);
      b.addListener(noop);

      expect(a.value, 10);
      expect(b.value, 11);

      flag.value = true;
      expect(() => a.value, throwsStateError);
    });

    test(
        'deep indirect LxComputed cycle throws StateError without exhausting memory',
        () {
      final flag = false.lx;
      final x = 0.lx;
      late LxComputed<int> a;
      late LxComputed<int> b;

      a = LxComputed(() => flag.value ? b.value + x.value : 10);
      LxReadable<int> tail = a;
      for (var i = 0; i < 80; i++) {
        final prev = tail;
        tail = LxComputed(() => prev.value + 1);
      }
      b = tail as LxComputed<int>;

      void noop() {}
      a.addListener(noop);
      b.addListener(noop);

      expect(b.value, 90);

      flag.value = true;
      expect(() => a.value, throwsStateError);
    });
  });

  group('lx computed batch update deferral', () {
    test('LxComputed batch update deferral', () {
      final dep = 0.lx;
      final computed = LxComputed(() => dep.value * 2);
      expect(computed.value, 0);

      bool notified = false;
      computed.addListener(() => notified = true);

      Lx.batch(() {
        dep.value = 1;
      });
      expect(notified, isTrue);
    });
  });

  group('lx computed dependency threshold', () {
    group('LxComputed Dependency Tracking Optimization', () {
      test('LxComputed optimizes dependency tracking for > 8 dependencies', () {
        final deps = List.generate(10, (i) => i.lx);
        final computed = LxComputed(() => deps.map((d) => d.value).join(','));
        expect(computed.value, '0,1,2,3,4,5,6,7,8,9');
        deps[9].value = 99;
        expect(computed.value, '0,1,2,3,4,5,6,7,8,99');
      });

      test('computed values remain valid with twenty dependencies', () {
        final deps = List.generate(20, (i) => i.lx);
        final computed = LxComputed(() {
          for (final d in deps) {
            d(); // Track each dependency while returning a constant value.
          }
          return 0;
        });
        expect(computed.value, 0);
        deps[0].value = 1;
        expect(computed.value, 0);
      });
    });

    group('_DependencyTracker Set Mode', () {
      test('switches to Set mode when more than 8 dependencies', () {
        final sources = List.generate(10, (i) => i.lx);
        final computed = LxComputed<int>(() {
          int sum = 0;
          for (final s in sources) {
            sum += s.value;
          }
          return sum;
        });
        computed.stream.listen((_) {});
        expect(computed.value, 45);
        sources[0].value = 100;
        expect(computed.value, 145);
        sources[9].value = 100;
        expect(computed.value, 236);
      });

      test('adds to Set after switching mode', () {
        final sources = List.generate(12, (i) => i.lx);
        final computed = LxComputed<int>(() {
          int sum = 0;
          for (final s in sources) {
            sum += s.value;
          }
          return sum;
        });
        computed.stream.listen((_) {});
        expect(computed.value, 66);
        sources[10].value = 100;
        sources[11].value = 200;
        expect(computed.value, 345);
      });
    });
  });

  group('lx computed graph change middleware', () {
    test('Sync Computed triggers onDependencyGraphChange via middleware', () {
      final capture = DepGraphCapture14();
      Lx.addMiddleware(capture);
      addTearDown(() => Lx.removeMiddleware(capture));

      final count = 0.lx;
      final doubleCount = LxComputed(() => count.value * 2);

      expect(doubleCount.value, 0);
      count.value++;
      expect(doubleCount.value, 2);
      expect(capture.capturedComputed, equals(doubleCount));
      expect(capture.capturedDeps, contains(count));
    });
  });

  group('lx computed proxy active', () {
    test('LxComputed value getter succeeds when proxy is active', () {
      final source = 10.lx;
      final computed = LxComputed<int>(() => source.value * 2);
      final tracker = _MockObserver();
      LxSpi.proxy = tracker;
      try {
        expect(computed.value, 20);
      } finally {
        LxSpi.proxy = null;
      }
    });
  });

  group('lx computed pull read graph change', () {
    test('Pull-on-read Sync Computed triggers onDependencyGraphChange', () {
      final capture = DepGraphCapture14();
      Lx.addMiddleware(capture);
      addTearDown(() => Lx.removeMiddleware(capture));

      final count = 10.lx;
      final computed = LxComputed(() => count.value * 5);
      final val = computed.value;

      expect(val, 50);
      expect(capture.capturedComputed, equals(computed));
      expect(capture.capturedDeps, contains(count));
    });
  });

  group('lx computed read error proxy', () {
    test('LxComputed handles error during read with active proxy', () {
      final consumer = LxComputed(() {
        try {
          throw 'Error!';
        } catch (_) {
          return LxError('Caught!', null);
        }
      });
      expect(consumer.value, isA<LxError>());
      expect(consumer.value.error, 'Caught!');
    });
  });

  group('lx computed reentrant', () {
    test('LxComputed re-entrant and updates (Active)', () {
      final source = 0.lx;
      late LxComputed<int> computed;

      computed = LxComputed(() {
        if (source.value == 1) return computed.value;
        return source.value;
      });

      final sub = computed.stream.listen((_) {});
      expect(computed.value, 0);

      source.value = 1;
      expect(computed.value, 0);

      sub.cancel();
    });
  });

  group('lx computed refresh transform', () {
    test('LxComputed refresh and transform', () {
      final c1 = 0.lx;
      final computed = LxComputed(() => c1.value);
      computed.refresh();
      expect(computed.value, 0);

      final sub = computed.stream.listen((_) {});
      computed.refresh();
      sub.cancel();

      final transformed = computed.transform((s) => s.map((v) => v));
      expect(transformed, isA<LxStream>());
    });
  });

  group('lx computed static deps active', () {
    test('LxComputed staticDeps (Active)', () {
      final a = 1.lx;
      final b = 2.lx;
      final c = LxComputed(() => a.value + b.value, staticDeps: true);
      c.addListener(() {}); // Make it active

      expect(c.value, 3);
      a.value = 10;
      expect(c.value, 12);
    });
  });

  group('lx computed static deps error', () {
    test('LxComputed staticDeps sync error', () {
      expect(
        () => LxComputed(() {
          throw 'sync_error';
        }, staticDeps: true),
        throwsA('sync_error'),
      );
    });
  });

  group('lx computed static deps', () {
    test('LxComputed staticDeps success', () {
      final v1 = LxVar(1);
      final c1 = LxComputed(() => v1.value + 10, staticDeps: true);
      expect(c1.value, 11);
      v1.value = 2;
      expect(c1.value, 12);
    });

    test(
      'active static computed values update when their dependency changes',
      () {
        final v = 0.lx;
        final c = LxComputed(() => v.value + 1, staticDeps: true);
        c.addListener(() {});
        expect(c.value, 1);
        v.value = 10;
        expect(c.value, 11);
      },
    );
  });

  group('static computed', () {
    group('Static LxComputed', () {
      test('Initialization tracks dependencies correctly', () {
        final a = 10.lx;
        final c = LxComputed(() => a.value * 2, staticDeps: true);

        expect(c.value, 20);
        a.value = 5;
        expect(c.value, 10);
      });

      test('staticDeps creates static computed', () {
        final a = 10.lx;
        final c = LxComputed(() => a.value * 2, staticDeps: true);

        expect(c.value, 20);
        a.value = 5;
        expect(c.value, 10);
      });

      test('updates value when dependencies change', () {
        final a = 1.lx;
        final b = 2.lx;
        final c = LxComputed(() => a.value + b.value, staticDeps: true);

        expect(c.value, 3);
        a.value = 2;
        expect(c.value, 4);
        b.value = 3;
        expect(c.value, 5);
      });

      test('STATIC nature: ignores new dependencies in branch switch', () {
        final switchVar = true.lx;
        final a = 10.lx; // Used in first run
        final b = 20.lx; // Used in second run (if dynamic)

        // Computed depends on 'switchVar' and EITHER 'a' or 'b'
        // Since staticDeps: true, it will lock the graph to [switchVar, a] after first run.
        final c = LxComputed(() {
          if (switchVar.value) {
            return a.value;
          } else {
            return b.value;
          }
        }, staticDeps: true);

        // Must be active to use dependency graph
        c.addListener(() {});

        // Initial run: switch=true -> deps: [switchVar, a]
        expect(c.value, 10);

        // Change 'a' -> should update
        a.value = 15;
        expect(c.value, 15);

        // Switch branch -> recomputes value, BUT keeps old deps [switchVar, a]
        switchVar.value = false;
        // It re-runs compute(), sees switch=false, returns b.value (20).
        expect(c.value, 20);

        // CRITICAL: Change 'b' -> should NOT update because it's not in the static graph
        b.value = 999;
        expect(c.value, 20); // Still 20, ignored 'b' update

        // Change 'a' -> should update (even though not currently used, it's in graph!)
        // Wait, if we change 'a', the dependency triggers recompute.
        // Recompute runs: returns b.value (999).
        a.value = 0;
        expect(c.value, 999); // 'a' triggered the update, which read fresh 'b'
      });

      test('STATIC nature: does not remove old dependencies', () {
        // Similar to above, verifying that 'a' remains a dependency even if unused
        final switchVar = true.lx;
        final a = 10.lx;

        final c = LxComputed(() {
          if (switchVar.value) return a.value;
          return 0;
        }, staticDeps: true);

        expect(c.value, 10);

        // Switch to branch that uses nothing
        switchVar.value = false;
        expect(c.value, 0);

        // Modify 'a' -> should still trigger recompute (useless, but proves static graph)
        // We can't easily check internal "dirty" state, but we can check side effects if we had them.
        // Instead, let's use a counter.
        // Reset switch for next test case
        switchVar.value = true;
        int computations = 0;
        final c2 = LxComputed(() {
          computations++;
          if (switchVar.value) return a.value;
          return 0;
        }, staticDeps: true);

        c2.addListener(() {});

        // Run 1
        expect(c2.value, 10);
        expect(
            computations, 1); // Optimized: only 1 build during initialization

        // Run 2 (switch change)
        switchVar.value = false;
        expect(c2.value, 0);
        expect(computations, 2);

        // Change 'a'. In dynamic computed, 'a' would be dropped. In static, it stays.
        // So changing 'a' should trigger a recompute.
        a.value = 99;
        // Note: c2 is dirty now, but hasn't recomputed yet (lazy).
        // Access value to trigger recompute.
        expect(c2.value, 0);
        expect(computations, 3); // Proves 'a' is still tracked
      });
    });
  });

  group('static deps isolation and sensitivity', () {
    test(
        'staticDeps LxComputed does not leak internal reads to outer LxComputed',
        () async {
      final trigger = 0.lx;
      final x = 1.lx;
      final inner = LxComputed(() => x.value > 0, staticDeps: true);
      var outerRuns = 0;
      final outer = LxComputed(() {
        outerRuns++;
        final _ = trigger.value;
        return inner.value ? 'positive' : 'non-positive';
      });

      void noop() {}
      inner.addListener(noop);
      outer.addListener(noop);
      expect(outer.value, 'positive');
      expect(outerRuns, 1);

      // Trigger outer recompute while inner is dirty so outer's tracker is on
      // proxy when inner executes its staticDeps fast path.
      Lx.batch(() {
        trigger.value = 1;
        x.value = -1;
      });
      expect(outer.value, 'non-positive');
      expect(outerRuns, 2);

      // Second write keeps inner == false -> outer must NOT recompute because
      // outer should depend on inner, not directly on x.
      x.value = -2;
      expect(outer.value, 'non-positive');
      expect(outerRuns, 2);

      await outer.dispose();
      await inner.dispose();
      await x.dispose();
      await trigger.dispose();
    });

    test('staticDeps LxComputed inherits late isSensitive toggle on recompute',
        () async {
      final secret = 'open'.lx;
      final derived =
          LxComputed(() => 'wrap:${secret.value}', staticDeps: true);
      void noop() {}
      derived.addListener(noop);

      expect(derived.value, 'wrap:open');
      expect(derived.isSensitive, isFalse);

      secret.isSensitive = true;
      secret.value = 'top-secret';
      expect(derived.value, 'wrap:top-secret');
      expect(derived.isSensitive, isTrue);

      await derived.dispose();
      await secret.dispose();
    });

    test('failing LxComputed inherits sensitivity before reporting error',
        () async {
      final trigger = false.lx;
      final secret = LxVar<String>('s3cr3t', isSensitive: true);
      final failing = LxComputed<String>(() {
        if (!trigger.value) return 'safe';
        final raw = secret.value;
        throw StateError('invalid:$raw');
      });
      void noop() {}
      failing.addListener(noop);

      expect(failing.value, 'safe');
      expect(failing.isSensitive, isFalse);

      trigger.value = true;
      expect(() => failing.value, throwsStateError);
      expect(failing.isSensitive, isTrue);

      await failing.dispose();
      await secret.dispose();
      await trigger.dispose();
    });

    test('LxAsyncComputed with staticDeps inherits late isSensitive toggle',
        () async {
      final secret = 'initial'.lx;
      final derived =
          LxComputed.async(() async => 'v:${secret.value}', staticDeps: true);
      void noop() {}
      derived.addListener(noop);

      expect(await derived.wait, 'v:initial');
      expect(derived.isSensitive, isFalse);

      secret.isSensitive = true;
      secret.value = 'classified';
      expect(await derived.wait, 'v:classified');
      expect(derived.isSensitive, isTrue);

      await derived.dispose();
      await secret.dispose();
    });

    test(
      'staticDeps LxComputed and LxAsyncComputed isolate reads when evaluated inside an outer LxAsyncComputed',
      () async {
        final trigger = 0.lx;
        final x = 1.lx;
        final innerSync = LxComputed(() => x.value > 0, staticDeps: true);
        final innerAsync = LxComputed.async(
          () async => x.value > 0,
          staticDeps: true,
        );
        void noop() {}
        innerSync.addListener(noop);
        innerAsync.addListener(noop);
        expect(innerSync.value, isTrue);
        expect(await innerAsync.wait, isTrue);

        final gate = Completer<void>();
        var readCount = 0;
        final outer = LxComputed.async(() async {
          final _ = trigger.value;
          if (readCount++ == 0) {
            await gate.future;
          }
          // After awaiting, _asyncTrackerDepth > 0 while proxy is null; reading
          // dirty staticDeps innerSync and refreshing innerAsync must run cleanly
          // without leaking x into outer.
          final syncResult = innerSync.value;
          innerAsync.refresh();
          return syncResult;
        });
        outer.addListener(noop);
        await Future<void>.delayed(Duration.zero);

        // Dirty innerSync right before outer resumes after await.
        x.value = -1;
        gate.complete();
        expect(await outer.wait, isFalse);

        await outer.dispose();
        await innerAsync.dispose();
        await innerSync.dispose();
        await x.dispose();
        await trigger.dispose();
      },
    );

    test(
      'LxAsyncComputed inherits late isSensitive toggle before publishing async error',
      () async {
        final secret = 'ok'.lx;
        var fail = false;
        final gate = Completer<void>();
        final derived = LxComputed.async(() async {
          final raw = secret.value;
          if (fail) {
            await gate.future;
            throw StateError('bad:$raw');
          }
          return raw;
        }, staticDeps: true);
        void noop() {}
        derived.addListener(noop);

        expect(await derived.wait, 'ok');
        expect(derived.isSensitive, isFalse);

        fail = true;
        secret.value = 'classified';
        await Future<void>.delayed(Duration.zero);
        // Mark source sensitive while the async error execution is already in flight.
        secret.isSensitive = true;
        gate.complete();
        await expectLater(derived.wait, throwsStateError);
        expect(derived.isSensitive, isTrue);

        await derived.dispose();
        await secret.dispose();
      },
    );
  });

  group('mutable result notification', () {
    test('eager LxComputed notifies downstream when returning mutated list',
        () async {
      final items = <int>[].lx;
      final alias = LxComputed(() => items.value, eager: true);
      final length = LxComputed(() => alias.value.length);
      final observed = <int>[];
      length.addListener(() => observed.add(length.value));

      expect(length.value, 0);

      items.add(1);
      expect(length.value, 1);
      expect(observed, [1]);

      await length.dispose();
      await alias.dispose();
      await items.dispose();
    });

    test('stream-observed LxComputed emits and notifies on mutated list',
        () async {
      final items = <int>[].lx;
      final alias = LxComputed(() => items.value);
      final streamLengths = <int>[];
      final sub = alias.stream.listen((list) => streamLengths.add(list.length));
      final length = LxComputed(() => alias.value.length);
      void noop() {}
      length.addListener(noop);

      expect(length.value, 0);

      items.add(42);
      await Future<void>.delayed(Duration.zero);

      expect(length.value, 1);
      expect(streamLengths, [1]);

      await sub.cancel();
      await length.dispose();
      await alias.dispose();
      await items.dispose();
    });
  });

  group('subscription throw cleanup', () {
    tearDown(LevitReactiveMiddleware.clear);

    test(
        'computed does not leave dangling listener when source onListen throws',
        () async {
      var failListen = true;
      final source = LxVar<int>(
        1,
        onListen: () {
          if (failListen) {
            failListen = false;
            throw StateError('onListen-failed');
          }
        },
      );
      final derived = LxComputed(() => source.value * 2);

      expect(() => derived.addListener(() {}), throwsStateError);
      await derived.dispose();

      expect(source.hasListener, isFalse);
      await source.dispose();
    });

    test('LxBase stays active-synchronized when listener middleware throws',
        () async {
      final middleware = _ThrowingListenerMiddleware();
      Lx.addMiddleware(middleware);

      var active = false;
      final source = LxVar<int>(
        0,
        onListen: () => active = true,
        onCancel: () => active = false,
      );
      void listener() {}

      middleware.throwOnStart = true;
      expect(() => source.addListener(listener), throwsStateError);
      expect(source.hasListener, isTrue);
      expect(active, isTrue);

      middleware.throwOnStart = false;
      middleware.throwOnStop = true;
      expect(() => source.removeListener(listener), throwsStateError);
      expect(source.hasListener, isFalse);
      expect(active, isFalse);

      middleware.throwOnStop = false;
      await source.dispose();
    });
  });

  group('waiting on recompute', () {
    test('the default waits on first activation and keeps success on recompute',
        () async {
      final source = 1.lx;
      addTearDown(source.dispose);
      final result = LxAsyncComputed(() async => source(), initial: 0);
      addTearDown(result.dispose);

      result.addListener(() {});
      expect(result.isWaiting, isTrue);
      expect(result.lastValue, 0);
      expect(await result.wait, 1);

      source.value = 2;
      expect(result.isSuccess, isTrue);
      expect(result.lastValue, 1);
      expect(await result.wait, 2);
    });

    for (final (setting, expected) in [
      (false, false),
      (true, true),
    ]) {
      test(
        'emitWaitingOnRecompute=$setting gives waiting=$expected on recompute',
        () async {
          final source = 1.lx;
          addTearDown(source.dispose);
          Future<int> read() async => source();
          final results = [
            LxAsyncComputed(
              read,
              emitWaitingOnRecompute: setting,
            ),
            LxComputed.async(
              read,
              emitWaitingOnRecompute: setting,
            ),
            LxComputed.deferred(
              () => source(),
              emitWaitingOnRecompute: setting,
            ),
          ];
          for (final result in results) {
            addTearDown(result.dispose);
            result.addListener(() {});
            expect(result.isWaiting, isTrue);
            expect(await result.wait, 1);
          }

          source.value = 2;
          for (final result in results) {
            expect(result.isWaiting, expected);
            expect(result.lastValue, 1);
          }
          for (final result in results) {
            expect(await result.wait, 2);
            expect(result.isSuccess, isTrue);
          }
        },
      );
    }
  });
}
