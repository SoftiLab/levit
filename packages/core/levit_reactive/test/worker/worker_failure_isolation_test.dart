import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  late List<Object> uncaught;
  setUp(() => uncaught = []);

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> guarded(Future<void> Function() body) {
    final done = Completer<void>();
    runZonedGuarded(
        () => body().then(done.complete, onError: done.completeError),
        (error, _) => uncaught.add(error));
    return done.future;
  }

  group('A monitored worker whose statistics listener fails', () {
    for (final concurrency in LxAsyncConcurrency.values) {
      test('keeps running synchronous callbacks (${concurrency.name})', () {
        final source = 0.lx;
        final runs = <int>[];
        final worker = LxWorker(source, runs.add,
            enableMonitoring: true, concurrency: concurrency);
        void fail() => throw StateError('statistics');
        worker.addListener(fail);

        expect(() => source.value = 1, throwsStateError);
        worker.removeListener(fail);
        source.value = 2;
        source.value = 3;

        expect(runs, [1, 2, 3]);
        expect(worker.value.runCount, 3);
        expect(worker.value.error, isNull);
      });
    }

    test('keeps running asynchronous callbacks and its trailing value',
        () async {
      await guarded(() async {
        final source = 0.lx;
        final runs = <int>[];
        final worker = LxWorker<int>(source, (value) async {
          await null;
          runs.add(value);
        },
            enableMonitoring: true,
            concurrency: LxAsyncConcurrency.exhaustLatest);
        worker.addListener(() {
          if (worker.value.runCount == 1) throw StateError('finished');
        });

        source.value = 1;
        source.value = 2;
        await settle();
        expect(runs, [1, 2]);
        await worker.close();
      });
      // The first run fails its listener on completion. The trailing run fails
      // it again while its count is still 1.
      expect(uncaught, everyElement(isStateError));
      expect(uncaught, hasLength(2));
    });

    test('passes a failure to start an asynchronous run to the writer',
        () async {
      final source = 0.lx;
      final runs = <int>[];
      final worker = LxWorker<int>(source, (value) async => runs.add(value),
          enableMonitoring: true,
          concurrency: LxAsyncConcurrency.exhaustLatest);
      void fail() => throw StateError('started');
      worker.addListener(fail);

      expect(() => source.value = 1, throwsStateError);
      worker.removeListener(fail);
      await settle();
      source.value = 2;
      await settle();

      expect(runs, [1, 2]);
      await worker.close();
    });
  });

  test('the writer gets the first failure and the trailing value still runs',
      () async {
    await guarded(() async {
      final source = 0.lx;
      final runs = <int>[];
      final worker = LxWorker<int>(source, (value) {
        runs.add(value);
        if (value == 1) source.value = 2;
        throw StateError('run $value');
      }, concurrency: LxAsyncConcurrency.exhaustLatest);

      expect(
          () => source.value = 1,
          throwsA(isA<StateError>()
              .having((error) => error.message, 'message', 'run 1')));
      expect(runs, [1, 2]);
      await worker.close();
    });
    expect(uncaught.map((error) => (error as StateError).message), ['run 2']);
  });

  test('an error handler that fails after an async callback is reported',
      () async {
    await guarded(() async {
      final source = 0.lx;
      final worker = LxWorker<int>(
          source, (_) async => throw StateError('callback'),
          onProcessingError: (_, __) => throw ArgumentError('handler'));
      source.value = 1;
      await settle();
      expect(uncaught, [isArgumentError]);
      await worker.close();
    });
  });

  test('an error handler that fails during close joins the cleanup failure',
      () async {
    await guarded(() async {
      final source = 0.lx;
      final release = Completer<void>();
      final worker = LxWorker<int>(source, (_) async {
        await release.future;
        throw StateError('callback');
      }, onProcessingError: (_, __) => throw ArgumentError('handler'));
      source.value = 1;
      final closing = worker.close();
      release.complete();
      await expectLater(closing, throwsA(isA<LxCleanupException>()));
    });
    expect(uncaught, isEmpty);
  });
}
