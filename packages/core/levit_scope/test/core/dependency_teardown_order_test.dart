import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

abstract class _Service extends LevitScopeDisposable {
  _Service(this.closed, {this.setUp, this.pause = false});
  final List<String> closed;
  final void Function()? setUp;
  final bool pause;

  @override
  void onInit() => setUp?.call();

  @override
  FutureOr<void> onClose() async {
    if (pause) await Future<void>.delayed(Duration.zero);
    closed.add('$runtimeType'.substring(1));
  }
}

class _Database extends _Service {
  _Database(super.closed, {super.setUp, super.pause});
}

class _Repository extends _Service {
  _Repository(super.closed, {super.setUp, super.pause});
}

class _Controller extends _Service {
  _Controller(super.closed, {super.setUp, super.pause});
}

abstract interface class _Port {}

class _Adapter extends _Service implements _Port {
  _Adapter(super.closed);
}

void main() {
  late LevitScope scope;
  late List<String> closed;
  setUp(() {
    scope = LevitScope.root('app');
    closed = [];
  });

  test('lookups inside a nested initialization count for the outer build',
      () async {
    scope.put(() {
      scope.runInitialization(
          () => scope.put(() => _Database(closed), tag: 'late'));
      scope.runInitialization(() => scope.find<_Database>(tag: 'late'));
      return _Repository(closed);
    });
    await scope.dispose();
    expect(closed, ['Repository', 'Database']);
  });

  for (final pause in [false, true]) {
    test(
        'a dependency registered after its consumer closes after it '
        '(${pause ? 'asynchronous' : 'synchronous'} cleanup)', () async {
      scope.lazyPut(() {
        scope.find<_Repository>();
        return _Controller(closed, pause: pause);
      });
      scope.lazyPut(() => _Repository(closed,
          setUp: () => scope.find<_Database>(), pause: pause));
      scope.lazyPut(() => _Database(closed, pause: pause));
      scope.find<_Controller>();

      await scope.dispose();

      expect(closed, ['Controller', 'Repository', 'Database']);
    });
  }

  test('reset follows the same order and forgets released registrations',
      () async {
    void register() {
      scope.lazyPut(() {
        scope.find<_Database>();
        return _Controller(closed);
      });
      scope.lazyPut(() => _Database(closed));
    }

    register();
    scope.find<_Database>();
    scope.find<_Controller>();
    await scope.reset();
    expect(closed, ['Controller', 'Database']);

    closed.clear();
    register();
    scope.find<_Database>();
    await scope.reset();
    expect(closed, ['Database']);
    await scope.dispose();
  });

  test('tags, aliases, factories, nested puts and async builders count',
      () async {
    scope.lazyPutAsync(() async {
      await scope.findAsync<_Database>(tag: 'main');
      scope.find<_Port>();
      scope.find<_Repository>();
      return _Controller(closed);
    });
    scope.lazyPutAsync(() async => _Database(closed), tag: 'main');
    scope.lazyPut(() => _Adapter(closed));
    scope.bindExisting<_Port, _Adapter>();
    scope.lazyPut(() => _Repository(closed), isFactory: true);
    await scope.findAsync<_Controller>();

    await scope.dispose();

    expect(closed.first, 'Controller');
    expect(closed, hasLength(4));
  });

  test('a value put by a lazy builder outlives the builder result', () async {
    scope.lazyPut(() {
      scope.put(() => _Database(closed));
      return _Controller(closed);
    });
    scope.find<_Controller>();
    await scope.dispose();
    expect(closed, ['Controller', 'Database']);
  });

  test('services that look each other up still close exactly once', () async {
    scope.lazyPut(
        () => _Controller(closed, setUp: () => scope.find<_Database>()));
    scope.lazyPut(
        () => _Database(closed, setUp: () => scope.find<_Controller>()));
    scope.find<_Controller>();
    await scope.dispose();
    expect(closed, unorderedEquals(['Controller', 'Database']));
  });

  test('unrelated registrations keep reverse registration order', () async {
    scope.lazyPut(() => _Database(closed));
    scope.lazyPut(() => _Repository(closed));
    scope.find<_Repository>();
    scope.find<_Database>();
    await scope.dispose();
    expect(closed, ['Repository', 'Database']);
  });

  test('an instance that builds itself later can declare its lookups',
      () async {
    final holder = scope.put(() => _Controller(closed));
    scope.lazyPut(() => _Database(closed));
    LsSpi.runConstruction(scope, holder, () => scope.find<_Database>());
    await scope.dispose();
    expect(closed, ['Controller', 'Database']);
  });
}
