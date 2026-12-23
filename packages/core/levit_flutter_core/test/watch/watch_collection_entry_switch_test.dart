import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  for (final (before, after) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
        'LWatch follows an entry that only its old dependency observed '
        '(several reads before: $before, after: $after)', (tester) async {
      final prices = LxMap<String, int>(initial: {'a': 1});
      final discount = LxComputed(() => prices['a']! - 1);
      final other = 0.lx;
      void keep() {}
      discount.addListener(keep);
      var direct = false;
      late StateSetter update;

      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(builder: (_, setState) {
          update = setState;
          return LWatch(() {
            final extra = (direct ? after : before) ? other.value : 0;
            return Text('${(direct ? prices['a']! : discount.value) + extra}');
          });
        }),
      ));
      discount.removeListener(keep);
      update(() => direct = true);
      await tester.pump();
      prices['a'] = 50;
      await tester.pump();

      expect(find.text('50'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(prices.observedChannelCount, 0);
    });
  }
}
