import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class Equivalent<T> extends LxVar<T> {
  Equivalent(super.value);
  @override
  bool operator ==(Object other) => other is Equivalent;
  @override
  int get hashCode => 1;
}

class Movable extends StatefulWidget {
  const Movable({super.key});
  @override
  State<Movable> createState() => _MovableState();
}

class _MovableState extends State<Movable> {
  String read() => context.levit.find<String>();
  @override
  Widget build(BuildContext context) => LSelectorBuilder<String>(
        read,
        (v) => Text(v, textDirection: TextDirection.ltr),
      );
}

void main() {
  testWidgets('replacing a source switches its subscription', (tester) async {
    final a = Equivalent(1), b = Equivalent(2);
    Widget view(Equivalent<int> source) =>
        LBuilder(source, (x) => Text('$x', textDirection: TextDirection.ltr));
    await tester.pumpWidget(view(a));
    await tester.pumpWidget(view(b));
    b.value = 3;
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(a.hasListener, isFalse);
    expect(b.hasListener, isFalse);
    await a.close();
    await b.close();
  });
  testWidgets('status subscriptions follow identity when sources compare equal',
      (tester) async {
    final a = Equivalent<LxStatus<int>>(LxSuccess(1)),
        b = Equivalent<LxStatus<int>>(LxSuccess(2));
    Widget view(Equivalent<LxStatus<int>> input) => LStatusBuilder<int>(input,
        onSuccess: (v) => Text('$v', textDirection: TextDirection.ltr));
    await tester.pumpWidget(view(a));
    await tester.pumpWidget(view(b));
    b.value = LxSuccess(3);
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(a.hasListener, isFalse);
    expect(b.hasListener, isFalse);
    await a.close();
    await b.close();
  });
  testWidgets('moving a stable selector reads the new scope', (tester) async {
    final selector = Movable(key: GlobalKey());
    Widget view(bool left) => Row(
          textDirection: TextDirection.ltr,
          children: [
            LScope.put<String>(
              () => 'A',
              child: left ? selector : const SizedBox(),
            ),
            LScope.put<String>(
              () => 'B',
              child: left ? const SizedBox() : selector,
            ),
          ],
        );
    await tester.pumpWidget(view(true));
    await tester.pumpWidget(view(false));
    final element = tester.element(find.byType(Text));
    expect(element.levit.find<String>(), 'B');
    expect(find.text('B'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('sensitive failures have a safe fallback', (tester) async {
    final source = LxVar<LxStatus<int>>(
      LxError<int>(StateError('SYNTHETIC_DETAIL')),
      isSensitive: true,
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LStatusBuilder<int>(source, onSuccess: (_) => const SizedBox()),
      ),
    );
    expect(find.textContaining('SYNTHETIC_DETAIL'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('SYNTHETIC_DETAIL')), findsNothing);
    expect(find.text('Unable to load data.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await source.close();
  });
}
