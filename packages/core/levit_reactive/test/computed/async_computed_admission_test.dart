import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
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
      await results.close();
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
    await page.close();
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
    await sum.close();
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
    await result.close();
  });
}
