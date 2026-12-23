import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

/// Runs [body] and returns the errors that reached its zone.
Future<List<Object>> uncaughtBy(Future<void> Function() body) async {
  final errors = <Object>[];
  final done = Completer<void>();
  runZonedGuarded(() async {
    await body();
    await Future<void>.delayed(Duration.zero);
    done.complete();
  }, (error, _) => errors.add(error));
  await done.future;
  return errors;
}

void main() {
  void failOnSuccess(LxReadable<LxStatus<int>> source) {
    source.addListener(() {
      if (source.value is LxSuccess<int>) throw StateError('observer');
    });
  }

  test('a future reports an observer error when it completes', () async {
    late final LxFuture<int> future;
    final errors = await uncaughtBy(() async {
      final result = Completer<int>();
      future = LxFuture(result.future);
      failOnSuccess(future);
      result.complete(1);
    });

    expect(errors, [isStateError]);
    expect(future.value.valueOrNull, 1);
    await future.close();
  });

  test('an async computed reports an observer error when it completes',
      () async {
    late final LxAsyncComputed<int> computed;
    final errors = await uncaughtBy(() async {
      computed = LxAsyncComputed(() async => 1);
      failOnSuccess(computed);
    });

    expect(errors, [isStateError]);
    expect(await computed.wait, 1);
    await computed.close();
  });

  test('an eager computed failing on a completed future is reported', () async {
    final errors = await uncaughtBy(() async {
      final result = Completer<int>();
      final future = LxFuture(result.future);
      LxComputed(() {
        if (future.value is LxSuccess<int>) throw StateError('derived');
        return 0;
      }, eager: true)
          .addListener(() {});
      result.complete(1);
    });

    expect(errors, [isStateError]);
  });
}
