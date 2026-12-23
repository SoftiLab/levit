import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test('the default waits on first activation and keeps success on recompute',
      () async {
    final source = 1.lx;
    addTearDown(source.close);
    final result = LxAsyncComputed(() async => source(), initial: 0);
    addTearDown(result.close);

    result.addListener(() {});
    expect(result.isWaiting, isTrue);
    expect(result.lastValue, 0);
    expect(await result.wait, 1);

    source.value = 2;
    expect(result.isSuccess, isTrue);
    expect(result.lastValue, 1);
    expect(await result.wait, 2);
  });

  for (final (setting, legacy, expected) in [
    (null, true, true),
    (false, true, false),
    (true, false, true),
  ]) {
    test(
      'emitWaitingOnRecompute=$setting and showWaiting=$legacy give waiting=$expected',
      () async {
        final source = 1.lx;
        addTearDown(source.close);
        Future<int> read() async => source();
        final results = [
          LxAsyncComputed(
            read,
            emitWaitingOnRecompute: setting,
            // ignore: deprecated_member_use_from_same_package
            showWaiting: legacy,
          ),
          LxComputed.async(
            read,
            emitWaitingOnRecompute: setting,
            // ignore: deprecated_member_use_from_same_package
            showWaiting: legacy,
          ),
          LxComputed.deferred(
            () => source(),
            emitWaitingOnRecompute: setting,
            // ignore: deprecated_member_use_from_same_package
            showWaiting: legacy,
          ),
        ];
        for (final result in results) {
          addTearDown(result.close);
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
}
