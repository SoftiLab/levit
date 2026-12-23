import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test('explicit refresh invalidates inactive and observed consumers',
      () async {
    var rate = 2;
    final amount = 10.lx;
    final price = LxComputed(() => rate * amount.value);
    final total = LxComputed(() => price.value + 5);
    expect(total.value, 25);
    rate = 3;
    price.refresh();
    expect(total.value, 35);
    final values = <int>[];
    total.addListener(() => values.add(total.value));
    expect(total.value, 35);
    values.clear();
    rate = 4;
    price.refresh();
    expect(values, [45]);
    rate = 5;
    price.refresh();
    expect(values, [45, 55]);
    await total.close();
    await price.close();
    await amount.close();
  });

  test('fixing a newly read input recovers a failed eager branch', () async {
    final enabled = false.lx;
    final divisor = 0.lx;
    final result =
        LxComputed(() => enabled.value ? 10 ~/ divisor.value : 5, eager: true);
    final values = <int>[];
    result.addListener(() => values.add(result.value));
    expect(() => enabled.value = true, throwsA(isA<UnsupportedError>()));
    divisor.value = 1;
    expect(values, [10]);
    enabled.value = false;
    expect(divisor.hasListener, isFalse);
    await result.close();
    await enabled.close();
    await divisor.close();
  });
}
