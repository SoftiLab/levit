import 'dart:async';

import 'package:levit_dart/levit_testing.dart';
import 'package:test/test.dart';

class _PlainTaskController extends LevitController with LevitTasksMixin {}

class _ReactiveTaskController extends LevitController
    with LevitReactiveTasksMixin {}

void main() {
  group('runLatestOrNull cancellation ergonomics', () {
    test(
      'LevitTasksMixin.runLatestOrNull returns result, null on supersede, and rethrows real errors',
      () async {
        final testScope = LevitTestScope(name: 'tasks_run_latest_or_null');
        addTearDown(testScope.close);
        final controller = testScope.put(_PlainTaskController.new);

        final direct = await controller.runLatestOrNull<int>(
          'load',
          (_) async => 7,
        );
        expect(direct, 7);

        final firstStarted = Completer<void>();
        final firstGate = Completer<int>();
        final firstFuture = controller.runLatestOrNull<int>('search', (
          ctx,
        ) async {
          firstStarted.complete();
          final value = await firstGate.future;
          ctx.throwIfCancelled();
          return value;
        });

        await firstStarted.future;
        final secondFuture = controller.runLatestOrNull<int>(
          'search',
          (_) async => 2,
        );
        firstGate.complete(1);

        expect(await firstFuture, isNull);
        expect(await secondFuture, 2);

        await expectLater(
          controller.runLatestOrNull<int>(
            'fail',
            (_) async => throw StateError('boom'),
          ),
          throwsStateError,
        );
      },
    );

    test(
      'LevitReactiveTasksMixin.runLatestOrNull returns result, null on supersede, and rethrows real errors',
      () async {
        final testScope = LevitTestScope(
          name: 'reactive_tasks_run_latest_or_null',
        );
        addTearDown(testScope.close);
        final controller = testScope.put(_ReactiveTaskController.new);

        final direct = await controller.runLatestOrNull<String>(
          'load',
          (_) async => 'ok',
        );
        expect(direct, 'ok');

        final firstStarted = Completer<void>();
        final firstGate = Completer<String>();
        final firstFuture = controller.runLatestOrNull<String>('search', (
          ctx,
        ) async {
          firstStarted.complete();
          final value = await firstGate.future;
          ctx.throwIfCancelled();
          return value;
        });

        await firstStarted.future;
        final secondFuture = controller.runLatestOrNull<String>(
          'search',
          (_) async => 'latest',
        );
        firstGate.complete('stale');

        expect(await firstFuture, isNull);
        expect(await secondFuture, 'latest');

        await expectLater(
          controller.runLatestOrNull<String>(
            'fail',
            (_) async => throw StateError('boom'),
          ),
          throwsStateError,
        );
      },
    );
  });
}
