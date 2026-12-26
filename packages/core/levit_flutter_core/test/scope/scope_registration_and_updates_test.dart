import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import '../helpers.dart';

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('LScope static factories and store resolution', () {
    for (final route in [false, true]) {
      testWidgets(
          '${route ? 'route' : 'widget'} factory helpers resolve fresh tagged instances',
          (tester) async {
        var created = 0;
        int build() => ++created;
        Future<int> buildAsync() async => ++created;
        const child = SizedBox();
        final inner = route
            ? LRouteScope.putFactoryAsync(buildAsync,
                tag: 'async', child: child)
            : LScope.putFactoryAsync(buildAsync, tag: 'async', child: child);
        await tester.pumpWidget(route
            ? LRouteScope.putFactory(build, tag: 'sync', child: inner)
            : LScope.putFactory(build, tag: 'sync', child: inner));
        expect(created, 0);
        final context = tester.element(find.byWidget(child));
        expect(context.levit.find<int>(tag: 'sync'), 1);
        expect(context.levit.find<int>(tag: 'sync'), 2);
        expect(await context.levit.findAsync<int>(tag: 'async'), 3);
        expect(await context.levit.findAsync<int>(tag: 'async'), 4);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }

    testWidgets('LScope.put registers and provides dependency', (tester) async {
      await tester.pumpWidget(
        LScope.put<TestController>(
          () => TestController()..count = 123,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Text(
                'Count: ${context.levit.find<TestController>().count}',
              ),
            ),
          ),
        ),
      );
      expect(find.text('Count: 123'), findsOneWidget);
    });

    testWidgets('LScope.lazyPut registers lazily and provides dependency', (
      tester,
    ) async {
      await tester.pumpWidget(
        LScope.lazyPut<TestController>(
          () => TestController()..count = 456,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Text(
                'Count: ${context.levit.find<TestController>().count}',
              ),
            ),
          ),
        ),
      );
      expect(find.text('Count: 456'), findsOneWidget);
    });

    testWidgets('LScope.lazyPutAsync registers async dependency', (
      tester,
    ) async {
      final completer = Completer<TestController>();
      await tester.pumpWidget(
        LScope.lazyPutAsync<TestController>(
          () => completer.future,
          child: MaterialApp(
            home: LView<TestController>.async(
              builder: (context, controller) =>
                  Text('Count: ${controller.count}'),
            ),
          ),
        ),
      );
      completer.complete(TestController()..count = 789);
      await tester.pumpAndSettle();
      expect(find.text('Count: 789'), findsOneWidget);
    });

    testWidgets('LevitContext resolves LevitStore via context.levit.findStore',
        (
      tester,
    ) async {
      final store = LevitStore<String>((ref) => 'store_value');
      String? resolvedValue;

      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            child: Builder(
              builder: (context) {
                resolvedValue = context.levit.findStore(store);
                return Text(resolvedValue ?? 'null');
              },
            ),
          ),
        ),
      );

      expect(resolvedValue, 'store_value');
      expect(find.text('store_value'), findsOneWidget);
    });
  });

  group('LScope update behavior', () {
    testWidgets(
      'LScope replaces its child when rebuilt without a dependency factory',
      (tester) async {
        await tester.pumpWidget(LScope(configure: null, child: Container()));
        await tester.pumpWidget(
          LScope(configure: null, child: const SizedBox()),
        );
        expect(find.byType(SizedBox), findsOneWidget);
      },
    );

    testWidgets('LScope rebuilds children when configure callback changes', (
      tester,
    ) async {
      int buildCount = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LScope(
            configure: (s) => s.put<String>(() => 'A', tag: 'tag1'),
            child: Builder(
              builder: (context) {
                buildCount++;
                return Text(context.levit.find<String>(tag: 'tag1'));
              },
            ),
          ),
        ),
      );

      expect(buildCount, 1);
      expect(find.text('A'), findsOneWidget);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LScope(
            configure: (s) => s.put<String>(() => 'B', tag: 'tag2'),
            child: Builder(
              builder: (context) {
                buildCount++;
                return Text(context.levit.find<String>(tag: 'tag1'));
              },
            ),
          ),
        ),
      );

      expect(buildCount, 2);
      expect(find.text('A'), findsOneWidget);
    });
  });
}
