import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  int failsAtFour(int value) =>
      value == 4 ? throw StateError('four') : value * 10;

  for (final sources in [1, 2]) {
    testWidgets(
      'LWatch with $sources sources shows a failing selector and its recovery',
      (tester) async {
        final source = 1.lx;
        final other = 0.lx;
        final selected = source.select(failsAtFour);
        await tester.pumpWidget(
          LWatch(() {
            final prefix = sources == 2 ? '${other.value}:' : '';
            try {
              return Text('$prefix${selected.value}',
                  textDirection: TextDirection.ltr);
            } on StateError {
              return const Text('error', textDirection: TextDirection.ltr);
            }
          }),
        );
        expect(find.textContaining('10'), findsOneWidget);

        source.value = 4;
        await tester.pump();
        expect(find.text('error'), findsOneWidget);

        source.value = 1;
        await tester.pump();
        expect(find.textContaining('10'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(selected.hasListener, isFalse);
      },
    );
  }

  testWidgets('LWatch rebuilds when a value derived from a selector fails', (
    tester,
  ) async {
    final source = 1.lx;
    final selected = source.select(failsAtFour);
    final label = LxComputed(() => 'v${selected.value}');
    await tester.pumpWidget(
      LWatch(() => Text(label.value, textDirection: TextDirection.ltr)),
    );

    source.value = 4;
    await tester.pump();
    expect(tester.takeException(), isStateError);

    source.value = 1;
    await tester.pump();
    expect(find.text('v10'), findsOneWidget);
  });
}
