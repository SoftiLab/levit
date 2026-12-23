import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class _Closing implements LevitDisposable {
  _Closing(this.name, this.closed, [this.gate]);
  final String name;
  final List<String> closed;
  final Future<void>? gate;

  @override
  Future<void> dispose() async {
    await gate;
    closed.add(name);
  }
}

class _Draining extends _Closing implements LevitDrainable {
  _Draining(super.name, super.closed);

  @override
  void requestCancel() {}

  @override
  Future<void> drain() => Completer<void>().future;
}

Matcher get _timedOut => throwsA(isA<LevitDisposalException>().having(
    (error) => error.failures.map((failure) => failure.error),
    'errors',
    everyElement(isA<TimeoutException>())));

void main() {
  const limit = Duration(milliseconds: 20);
  late LevitScope scope;
  late List<String> closed;
  setUp(() {
    scope = LevitScope.root('app');
    closed = [];
  });

  tearDown(() {
    LevitScope.defaultDrainTimeout = const Duration(seconds: 30);
  });

  test('the nearest scope that sets a limit decides, then the default', () {
    final child = scope.createScope('child');
    expect(LevitScope.defaultDrainTimeout, const Duration(seconds: 30));
    expect(child.drainTimeout, LevitScope.defaultDrainTimeout);

    LevitScope.defaultDrainTimeout = null;
    expect(child.drainTimeout, isNull);

    scope.drainTimeout = limit;
    expect(child.drainTimeout, limit);
    child.drainTimeout = null;
    expect(child.drainTimeout, isNull);
    child.drainTimeout = Duration.zero;
    expect(child.drainTimeout, Duration.zero);

    const negative = Duration(seconds: -1);
    expect(() => scope.drainTimeout = negative, throwsArgumentError);
    expect(
      () => LevitScope.defaultDrainTimeout = negative,
      throwsArgumentError,
    );
    expect(scope.drainTimeout, limit);
  });

  test('a stuck resource is reported by default and the rest closes', () async {
    LevitScope.defaultDrainTimeout = limit;
    final child = scope.createScope('child')
      ..put(() => _Closing('database', closed), tag: 'database')
      ..put(() => _Closing('stuck', closed, Completer<void>().future),
          tag: 'stuck');

    await expectLater(child.dispose(), _timedOut);

    expect(closed, ['database']);
  });

  test('teardown without a limit outlasts the default', () async {
    LevitScope.defaultDrainTimeout = Duration.zero;
    final gate = Completer<void>();
    scope
      ..drainTimeout = null
      ..put(() => _Closing('slow', closed, gate.future));
    final disposal = scope.dispose();
    await Future<void>.delayed(limit);
    expect(closed, isEmpty);

    gate.complete();
    await disposal;
    expect(closed, ['slow']);
  });

  Future<List<Duration>> timersDuring(Future<void> Function() body) async {
    final timers = <Duration>[];
    await runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          timers.add(duration);
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
    return timers;
  }

  test('only a limit set on a scope adds timers to the current zone', () async {
    final timers = await timersDuring(() async {
      for (final explicit in [false, true]) {
        final gate = Completer<void>();
        final owner = LevitScope.root('owner');
        if (explicit) owner.drainTimeout = const Duration(minutes: 1);
        owner.put(() => _Closing('resource', closed, gate.future));
        final disposal = owner.dispose();
        for (var i = 0; i < 20; i++) {
          await null;
        }
        gate.complete();
        await disposal;
      }
    });

    expect(timers, [const Duration(minutes: 1)]);
  });

  test('a resource that closes without waiting needs no timer', () async {
    final timers = await timersDuring(() async {
      final owner = LevitScope.root('owner')
        ..drainTimeout = const Duration(minutes: 1)
        ..put(() => _Closing('resource', closed, Future.value()));
      await owner.dispose();
    });

    expect(closed, ['resource']);
    expect(timers, isEmpty);
  });

  test('a late failure of abandoned cleanup is not reported twice', () async {
    final gate = Completer<void>();
    scope
      ..drainTimeout = limit
      ..put(() => _Closing('stuck', closed, gate.future));
    await expectLater(scope.dispose(), _timedOut);

    // An unhandled error would fail this test.
    gate.completeError(StateError('late'));
    await Future<void>.delayed(Duration.zero);
  });

  test('a resource that never closes does not keep the others open', () async {
    scope
      ..drainTimeout = limit
      ..put(() => _Closing('database', closed), tag: 'database')
      ..put(() => _Closing('stuck', closed, Completer<void>().future),
          tag: 'stuck');

    await expectLater(scope.dispose(), _timedOut);

    expect(closed, ['database']);
    expect(scope.isDisposed, isTrue);
  });

  test('work that never drains is abandoned after its limit', () async {
    scope
      ..drainTimeout = limit
      ..put(() => _Closing('database', closed), tag: 'database')
      ..put(() => _Draining('worker', closed), tag: 'worker');

    await expectLater(scope.dispose(), _timedOut);

    expect(closed, ['worker', 'database']);
  });

  for (final isFactory in [false, true]) {
    test(
        'a late ${isFactory ? 'factory' : 'singleton'} result closes instead '
        'of leaking', () async {
      final gate = Completer<void>();
      scope
        ..drainTimeout = limit
        ..put(() => _Closing('database', closed), tag: 'database')
        ..lazyPutAsync(() async {
          await gate.future;
          return _Closing('late', closed);
        }, isFactory: isFactory);
      final lookup = expectLater(scope.findAsync<_Closing>(), throwsStateError);

      await expectLater(scope.dispose(), _timedOut);
      expect(closed, ['database']);

      gate.complete();
      await lookup;
      await Future<void>.delayed(Duration.zero);
      expect(closed, ['database', 'late']);
    });
  }

  test('work that settles in time reports nothing', () async {
    scope
      ..drainTimeout = const Duration(seconds: 30)
      ..put(() => _Closing('slow', closed,
          Future<void>.delayed(const Duration(milliseconds: 5))));
    await scope.dispose();
    expect(closed, ['slow']);
  });
}
