import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  testWidgets('a watch follows its sources while their number changes',
      (tester) async {
    final sources = List.generate(40, (i) => i.lx);
    final shown = <int>{}.lx;
    var sum = 0;

    await tester.pumpWidget(LWatch(() {
      sum = 0;
      for (final index in shown.value) {
        // Repeated reads must not subscribe twice.
        sum += sources[index].value + sources[index].value;
      }
      return const SizedBox();
    }));

    Future<void> show(Set<int> indexes) async {
      shown.value = indexes;
      await tester.pump();
      for (var i = 0; i < sources.length; i++) {
        expect(sources[i].hasListener, indexes.contains(i),
            reason: 'source $i while showing $indexes');
      }
      for (final index in indexes) {
        sources[index].value++;
      }
      await tester.pump();
      expect(
          sum, indexes.fold(0, (sum, index) => sum + 2 * sources[index].value));
    }

    await show({0, 1, 2});
    await show({2, 1, 5, 6});
    await show({for (var i = 0; i < 40; i++) i});
    await show({for (var i = 39; i > 10; i -= 2) i});
    await show({3, 39});
    await show({});
    await show({for (var i = 0; i < 9; i++) i});

    await tester.pumpWidget(const SizedBox());
    expect(sources.any((source) => source.hasListener), isFalse);
  });
}
