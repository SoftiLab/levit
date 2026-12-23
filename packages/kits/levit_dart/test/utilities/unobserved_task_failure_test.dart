import 'dart:async';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';

class _Plain extends LevitController with LevitTasksMixin {
  _Plain([this.onTaskError]);
  @override
  final void Function(Object, StackTrace)? onTaskError;
}

class _Reactive extends LevitController with LevitReactiveTasksMixin {}

Never _fail(LevitTaskContext _) => throw StateError('failed');

Future<List<Object>> _uncaught(Future<void> Function() body) async {
  final errors = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() async {
    await body();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    done.complete();
  }, (error, _) => errors.add(error));
  await done.future;
  return errors;
}

void main() {
  late LevitTaskEngine engine;
  setUp(() => engine = LevitTaskEngine(maxConcurrent: 2));
  tearDown(() => engine.dispose());

  test('a failure that nobody observes reaches the zone', () async {
    final errors = await _uncaught(() async {
      unawaited(engine.schedule<void>(_fail));
      unawaited(engine.rootGroup.schedule<void>(_fail));
    });
    expect(errors, [isStateError, isStateError]);
  });

  test('controller tasks report it with or without reactive state', () async {
    final scope = Levit.createScope('owner');
    addTearDown(scope.dispose);
    final plain = scope.put(_Plain.new);
    final reactive = scope.put(_Reactive.new);
    final errors = await _uncaught(() async {
      unawaited(plain.runTask<void>(_fail));
      unawaited(reactive.runTask<void>(_fail, id: 'load'));
    });
    expect(errors, [isStateError, isStateError]);
    expect(reactive.taskStatus<void>('load'), isA<LxError<void>>());
  });

  test('every way of observing or handling it keeps the zone quiet', () async {
    final handled = <Object>[];
    final scope = Levit.createScope('owner');
    addTearDown(scope.dispose);
    final plain =
        scope.put(() => _Plain((error, _) => handled.add('controller')));
    final reactive = scope.put(_Reactive.new);
    final errors = await _uncaught(() async {
      await expectLater(engine.schedule<void>(_fail), throwsStateError);
      engine.schedule<int>(_fail).ignore();
      expect(await engine.schedule<int>(_fail).catchError((_) => 1), 1);
      expect(
          await engine
              .schedule<int>(_fail)
              .timeout(const Duration(seconds: 1))
              .onError((_, __) => 2),
          2);
      await expectLater(
          engine.schedule<int>(_fail).asStream(), emitsError(isStateError));
      await expectLater(
          engine.schedule<int>(_fail).whenComplete(() {}), throwsStateError);
      expect(await engine.submit<void>(_fail).outcome,
          isA<LevitTaskFailure<void>>());
      engine.submit<void>(_fail);
      unawaited(engine.schedule<void>(_fail,
          onError: (error, _) => handled.add('task')));
      unawaited(plain.runTask<void>(_fail));
      unawaited(reactive.runTask<void>(_fail,
          onError: (error, _) => handled.add('reactive')));
    });
    expect(errors, isEmpty);
    expect(handled, unorderedEquals(['task', 'controller', 'reactive']));
  });

  test('an error thrown by the handler is not lost', () async {
    final errors = await _uncaught(() async {
      unawaited(engine.schedule<void>(_fail,
          onError: (_, __) => throw ArgumentError('handler')));
    });
    expect(errors, [isArgumentError]);
  });

  test('joined callers report one failure once', () async {
    final errors = await _uncaught(() async {
      for (var i = 0; i < 3; i++) {
        unawaited(engine.schedule<void>((_) async {
          await Future<void>.delayed(Duration.zero);
          throw StateError('failed');
        }, id: 'join', conflictPolicy: LevitTaskConflictPolicy.join));
      }
    });
    expect(errors, hasLength(1));
  });

  test('cancelled, superseded and dropped work stays quiet', () async {
    final errors = await _uncaught(() async {
      Future<void> wait(LevitTaskContext context) => context.cancelled;
      unawaited(engine.schedule(wait, id: 'search'));
      unawaited(engine.schedule(wait,
          id: 'search', conflictPolicy: LevitTaskConflictPolicy.restart));
      unawaited(engine.schedule(wait,
          id: 'search', conflictPolicy: LevitTaskConflictPolicy.drop));
      engine.cancelAll();
    });
    expect(errors, isEmpty);
  });

  test('a child group reports its failures through its own result', () async {
    final errors = await _uncaught(() async {
      await expectLater(
        engine.rootGroup.runGroup((group) {
          unawaited(group.schedule<void>(_fail));
        }),
        throwsA(isA<LevitTaskGroupException>()),
      );
    });
    expect(errors, isEmpty);
  });
}
