import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _BridgedService {
  final String value;
  _BridgedService(this.value);
}

void main() {
  tearDown(() => Levit.reset(force: true));

  group('Scope bridging on reactive widgets', () {
    testWidgets('LWatch bridges ancestor LScope into Levit.find', (
      tester,
    ) async {
      Levit.put(() => _BridgedService('Global'), tag: 'test');

      String? foundValue;
      Object? caughtError;

      await tester.pumpWidget(
        LScope(
          configure: (scope) {
            scope.put(() => _BridgedService('Scoped'), tag: 'test');
          },
          child: LWatch(() {
            try {
              foundValue = Levit.find<_BridgedService>(tag: 'test').value;
            } catch (e) {
              caughtError = e;
            }
            return Container();
          }),
        ),
      );

      expect(foundValue, 'Scoped');
      expect(caughtError, isNull);
    });

    testWidgets('LWatch.value bridges ancestor LScope into Levit.find', (
      tester,
    ) async {
      Levit.put(() => _BridgedService('Global'), tag: 'test');

      final count = LxVar(0);
      addTearDown(count.dispose);
      String? foundValue;

      await tester.pumpWidget(
        LScope(
          configure: (scope) {
            scope.put(() => _BridgedService('Scoped'), tag: 'test');
          },
          child: LWatch.value(count, (val) {
            foundValue = Levit.find<_BridgedService>(tag: 'test').value;
            return Container();
          }),
        ),
      );

      expect(foundValue, 'Scoped');
    });

    testWidgets(
        'LWatch.value and LWatch track scope replacement and reparenting', (
      tester,
    ) async {
      final tick = 0.lx;
      final status = LxVar<LxStatus<int>>(const LxSuccess(1));
      final scopeKey = GlobalKey();
      final watchKey = GlobalKey();
      final builderKey = GlobalKey();
      final selectorKey = GlobalKey();
      final statusKey = GlobalKey();

      addTearDown(() async {
        await tick.dispose();
        await status.dispose();
      });

      Widget buildTree({required String generation, required bool moveChild}) {
        final reactiveRow = Row(
          children: [
            LWatch(
              key: watchKey,
              () => Text('W:${Levit.find<String>()}:${tick()}'),
            ),
            LWatch.value(
              tick,
              key: builderKey,
              (v) => Text('B:${Levit.find<String>()}:$v'),
            ),
            LWatch.select(
              () => tick() * 2,
              key: selectorKey,
              (v) => Text('S:${Levit.find<String>()}:$v'),
            ),
            LWatch.status(
              status,
              key: statusKey,
              onSuccess: (v) => Text('ST:${Levit.find<String>()}:$v'),
            ),
          ],
        );

        return Directionality(
          textDirection: TextDirection.ltr,
          child: LScope(
            key: scopeKey,
            args: [generation],
            configure: (scope) {
              scope.put<String>(() => generation);
            },
            child: moveChild ? SizedBox(child: reactiveRow) : reactiveRow,
          ),
        );
      }

      await tester.pumpWidget(buildTree(generation: 'gen1', moveChild: false));
      expect(find.text('W:gen1:0'), findsOneWidget);
      expect(find.text('B:gen1:0'), findsOneWidget);
      expect(find.text('S:gen1:0'), findsOneWidget);
      expect(find.text('ST:gen1:1'), findsOneWidget);

      tick.value = 1;
      await tester.pump();
      expect(find.text('W:gen1:1'), findsOneWidget);
      expect(find.text('B:gen1:1'), findsOneWidget);
      expect(find.text('S:gen1:2'), findsOneWidget);

      await tester.pumpWidget(buildTree(generation: 'gen2', moveChild: false));
      await tester.pump();
      expect(find.text('W:gen2:1'), findsOneWidget);
      expect(find.text('B:gen2:1'), findsOneWidget);
      expect(find.text('S:gen2:2'), findsOneWidget);
      expect(find.text('ST:gen2:1'), findsOneWidget);

      await tester.pumpWidget(buildTree(generation: 'gen2', moveChild: true));
      tick.value = 2;
      status.value = const LxSuccess(9);
      await tester.pump();
      expect(find.text('W:gen2:2'), findsOneWidget);
      expect(find.text('B:gen2:2'), findsOneWidget);
      expect(find.text('S:gen2:4'), findsOneWidget);
      expect(find.text('ST:gen2:9'), findsOneWidget);
    });
  });
}
