import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:test/test.dart';

class _A {}

class _B {}

class _C {}

final class _Node {
  _Node(this.child);
  final _Node? child;
}

Matcher _circular([String? path]) => throwsA(isA<StateError>()
    .having((error) => error.message, 'message', contains(path ?? 'Circular')));

void main() {
  const limit = Duration(seconds: 3);
  late LevitScope scope;
  setUp(() => scope = LevitScope.root('app'));
  tearDown(() => scope.dispose().timeout(limit));

  test('synchronous lazy singletons name the cycle and stay usable', () {
    var broken = true;
    scope.lazyPut<_A>(() {
      scope.find<_B>();
      return _A();
    });
    scope.lazyPut<_B>(() {
      if (broken) scope.find<_C>();
      return _B();
    });
    scope.lazyPut<_C>(() {
      scope.find<_A>();
      return _C();
    });

    expect(() => scope.find<_A>(), _circular('_A -> _B -> _C -> _A'));

    broken = false;
    expect(scope.find<_A>(), isA<_A>());
    expect(scope.find<_C>(), isA<_C>());
  });

  test('a cycle through a child scope is detected', () {
    final child = scope.createScope('child');
    child.lazyPut<_A>(() {
      child.find<_B>();
      return _A();
    });
    child.lazyPut<_B>(() {
      child.find<_A>();
      return _B();
    });
    expect(() => child.find<_A>(), _circular());
  });

  for (final yields in [false, true]) {
    test(
        'asynchronous singletons reject a cycle '
        '${yields ? 'found after an await' : 'found synchronously'}', () async {
      Future<void> pause() async {
        if (yields) await Future<void>.delayed(Duration.zero);
      }

      scope.lazyPutAsync<_A>(() async {
        await pause();
        await scope.findAsync<_B>();
        return _A();
      });
      scope.lazyPutAsync<_B>(() async {
        await pause();
        await scope.findAsync<_A>();
        return _B();
      });

      await expectLater(scope.findAsync<_A>().timeout(limit), _circular());
      await expectLater(scope.findAsync<_B>().timeout(limit), _circular());
    });
  }

  test('lookups started independently cannot wait for each other', () async {
    final gate = Completer<void>();
    scope.lazyPutAsync<_A>(() async {
      await gate.future;
      await scope.findAsync<_B>();
      return _A();
    });
    scope.lazyPutAsync<_B>(() async {
      await gate.future;
      await scope.findAsync<_C>();
      return _B();
    });
    scope.lazyPutAsync<_C>(() async {
      await gate.future;
      await scope.findAsync<_A>();
      return _C();
    });
    final lookups = Future.wait([
      scope.findAsync<_A>(),
      scope.findAsync<_B>(),
      scope.findAsync<_C>(),
    ]);
    gate.complete();

    await expectLater(lookups.timeout(limit), _circular());
  });

  test('waits inside a nested initialization belong to the outer build',
      () async {
    final gate = Completer<void>();
    scope
      ..lazyPutAsync<_A>(() async {
        await gate.future;
        await scope.runInitialization(() => scope.findAsync<_B>());
        return _A();
      })
      ..lazyPutAsync<_B>(() async {
        await gate.future;
        await scope.runInitialization(() => scope.findAsync<_A>());
        return _B();
      });
    final lookups = [scope.findAsync<_A>(), scope.findAsync<_B>()];
    final failures = Future.wait([
      for (final lookup in lookups) expectLater(lookup, _circular()),
    ]);
    gate.complete();
    await failures.timeout(limit);
  });

  test('independent singleton lookups detect a cycle through an async factory',
      () async {
    final gate = Completer<void>();
    scope.lazyPutAsync<_A>(() async {
      await gate.future;
      await scope.findAsync<_C>();
      return _A();
    });
    scope.putFactoryAsync<_C>(() async {
      await scope.findAsync<_B>();
      return _C();
    });
    scope.lazyPutAsync<_B>(() async {
      await gate.future;
      await scope.findAsync<_A>();
      return _B();
    });
    final a = scope.findAsync<_A>();
    final b = scope.findAsync<_B>();
    gate.complete();
    await Future.wait([
      expectLater(a.timeout(limit), _circular()),
      expectLater(b.timeout(limit), _circular()),
    ]);
  });

  test('independent builders can share one unfinished dependency', () async {
    final gate = Completer<void>();
    scope.lazyPutAsync<_C>(() async {
      await gate.future;
      return _C();
    });
    scope.lazyPutAsync<_A>(() async {
      await scope.findAsync<_C>();
      return _A();
    });
    scope.lazyPutAsync<_B>(() async {
      await scope.findAsync<_C>();
      await scope.findAsync<_A>();
      return _B();
    });
    final lookups =
        Future.wait<Object>([scope.findAsync<_B>(), scope.findAsync<_A>()]);
    gate.complete();
    expect(await lookups.timeout(limit), hasLength(2));
  });

  test('factories may recurse to a limit but not forever', () async {
    var remaining = 20;
    scope.putFactory<_Node>(
      () => _Node(remaining-- > 0 ? scope.find<_Node>() : null),
    );
    expect(scope.find<_Node>().child, isNotNull);

    scope.putFactoryAsync<_A>(
      () async {
        await scope.findAsync<_A>();
        return _A();
      },
    );
    await expectLater(scope.findAsync<_A>().timeout(limit), _circular());
  });
}
