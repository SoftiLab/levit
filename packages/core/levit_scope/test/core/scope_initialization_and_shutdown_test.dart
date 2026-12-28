import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_scope/levit_scope.dart';
import 'package:test/test.dart';

class _Resource implements LevitDisposable {
  _Resource(this.close);
  final FutureOr<void> Function() close;

  @override
  FutureOr<void> dispose() => close();
}

void main() {
  test('async cleanup keeps its owner and shares one failure with all callers',
      () async {
    final owner = LevitScope.root('owner');
    final other = LevitScope.root('caller');
    final release = Completer<void>();
    final failure = StateError('cleanup');
    var calls = 0;
    owner.put(() => _Resource(() async {
          calls++;
          await release.future;
          expect(Ls.currentScope, same(owner));
          expect(owner.dispose, throwsStateError);
          throw failure;
        }));
    final closing = other.run(owner.dispose);
    expect(owner.dispose(), same(closing));
    expect(owner.isDisposed, isFalse);
    release.complete();
    final matcher = throwsA(isA<LevitDisposalException>().having(
        (error) => error.failures.single.error, 'cause', same(failure)));
    await expectLater(closing, matcher);
    expect(owner.dispose(), same(closing));
    await expectLater(owner.dispose(), matcher);
    expect(calls, 1);
    await other.dispose();
  });

  test('a plain resource cannot await its own disposing scope', () {
    fakeAsync((clock) {
      final scope = LevitScope.root('recursive')..drainTimeout = null;
      scope.put(() => _Resource(scope.dispose));
      Object? failure;
      scope.dispose().catchError((Object error) {
        failure = error;
      });
      clock.flushMicrotasks();
      expect(scope.isDisposed, isTrue,
          reason: 'Disposal must reject the cycle even without a timeout');
      expect((failure as LevitDisposalException).failures.single.error,
          isStateError);
    });
  });

  for (final yieldFirst in [false, true]) {
    test(
        'awaiting the owning scope fails ${yieldFirst ? "after yielding" : "immediately"}',
        () {
      fakeAsync((clock) {
        final scope = LevitScope.root()
          ..drainTimeout = const Duration(seconds: 1);
        var closed = false;
        scope.put(
            () => _Resource(() {
                  closed = true;
                }),
            tag: 'other');
        scope.put(() => _Resource(() async {
              if (yieldFirst) await Future<void>.value();
              await scope.dispose();
            }));
        Object? failure;
        final closing = scope.dispose();
        expect(scope.dispose(), same(closing));
        closing.catchError((Object error) {
          failure = error;
        });
        clock.flushMicrotasks();
        expect(closed, isTrue);
        expect((failure as LevitDisposalException).failures.single.error,
            isStateError);
        expect(clock.pendingTimers, isEmpty);
      });
    });
  }

  test('a captured disposal future supports external listeners', () async {
    final scope = LevitScope.root();
    late Future<void> captured;
    scope.put(() => _Resource(() {
          captured = scope.dispose();
        }));
    final closing = scope.dispose();
    expect(captured, same(closing));
    var completed = false;
    await captured.timeout(const Duration(seconds: 1));
    await captured.whenComplete(() => completed = true);
    expect(completed, isTrue);
    await captured.catchError((Object error) => fail('unexpected failure'));
    await captured.asStream().drain<void>();
  });

  test('a child closing cannot join its parent disposal', () async {
    final parent = LevitScope.root();
    final child = parent.createScope('child');
    child.put(() => _Resource(parent.dispose));
    await expectLater(
        parent.dispose(),
        throwsA(isA<LevitDisposalException>().having(
            (error) => error.failures.single.error, 'cause', isStateError)));
  });

  test('pending initialization consumes one timeout budget per scope', () {
    fakeAsync((clock) {
      const limit = Duration(milliseconds: 30);
      final scope = LevitScope.root('pending')..drainTimeout = limit;
      for (var i = 0; i < 3; i++) {
        scope.lazyPutAsync<int>(() => Completer<int>().future, tag: '$i');
        scope.findAsync<int>(tag: '$i').ignore();
      }
      clock.flushMicrotasks();
      Duration? elapsed;
      Object? failure;
      scope.dispose().catchError((Object error) {
        elapsed = clock.elapsed;
        failure = error;
      });
      clock.elapse(const Duration(seconds: 1));
      expect(elapsed, limit);
      expect((failure as LevitDisposalException).failures.single.error,
          isA<TimeoutException>());
    });
  });

  test('a caller that fails first releases its outstanding waits', () async {
    final scope = LevitScope.root();
    addTearDown(scope.dispose);
    final release = Completer<String>();
    scope.lazyPutAsync<String>(() => release.future);
    var attempts = 0;
    scope.lazyPutAsync<int>(() async {
      if (++attempts == 1) {
        scope.findAsync<String>().ignore();
        throw StateError('interrupted');
      }
      return (await scope.findAsync<String>()).length;
    });
    await expectLater(scope.findAsync<int>(), throwsStateError);
    final retry = scope.findAsync<int>();
    release.complete('ok');
    expect(await retry, 2);
  });

  test('a failed async dependency attempt leaves no stale wait edge', () async {
    final scope = LevitScope.root('retry');
    addTearDown(scope.dispose);
    final firstFailed = Completer<void>(), release = Completer<void>();
    var attempts = 0;
    scope.lazyPutAsync<int>(() async {
      try {
        await scope.findAsync<String>();
      } on StateError {
        firstFailed.complete();
      }
      await release.future;
      return 42;
    });
    scope.lazyPutAsync<String>(() async {
      if (++attempts == 1) throw StateError('transient');
      return (await scope.findAsync<int>()).toString();
    });
    final a = scope.findAsync<int>();
    await firstFailed.future;
    final b = expectLater(scope.findAsync<String>(), completion('42'));
    release.complete();
    expect(await a, 42);
    await b;
  });
}
