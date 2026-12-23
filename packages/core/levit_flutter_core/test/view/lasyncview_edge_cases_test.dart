// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class MockMiddleware extends LevitReactiveMiddleware {
  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening =>
      (_, __) {};
  @override
  void Function(LxReactive, LxListenerContext?)? get stoppedListening =>
      (_, __) {};
  @override
  void Function(LxReactive, List<LxReactive>)? get onGraphChange => (_, __) {};
}

void main() {
  group('Async view errors and reactive widget lifecycle', () {
    setUpAll(() {
      LevitReactiveMiddleware.add(MockMiddleware());
    });

    testWidgets(
      'LAsyncView throws when neither builder nor buildView is supplied',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LAsyncView<int>(resolver: (context) => Future.value(1)),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isA<UnimplementedError>());
      },
    );

    testWidgets(
      'LAsyncView hides resolver details in the default error message',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LAsyncView<int>(
              resolver: (context) => Future.error('fail'),
              builder: (context, val) => Text('$val'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unable to load data.'), findsOneWidget);
        expect(tester.takeException(), 'fail');
        expect(find.textContaining('fail'), findsNothing);
      },
    );

    testWidgets(
      'LStatusBuilder renders success after an idle state and unmounts',
      (tester) async {
        final x = LxVar<LxStatus<int>>(LxIdle());

        await tester.pumpWidget(
          MaterialApp(
            home: LStatusBuilder<int>(x, onSuccess: (val) => Text('Val: $val')),
          ),
        );

        // Hits mount context (383, 389-393 in watch.dart)

        x.value = LxSuccess(42);
        await tester.pump();
        expect(find.text('Val: 42'), findsOneWidget);

        // Trigger unmount context (376 in watch.dart)
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'LStatusBuilder hides exception details in the default error message',
      (tester) async {
        final x = LxVar<LxStatus<int>>(LxError('err', StackTrace.empty));
        await tester.pumpWidget(
          MaterialApp(
            home: LStatusBuilder<int>(x, onSuccess: (v) => Text('$v')),
          ),
        );
        expect(find.text('Unable to load data.'), findsOneWidget);
        expect(find.textContaining('err'), findsNothing);
      },
    );

    testWidgets('LWatch mounts with graph-observing middleware', (
      tester,
    ) async {
      final x = 0.lx;
      await tester.pumpWidget(
        MaterialApp(
          home: LWatch(() {
            // Accessing x.value will now call addReactive on LWatch proxy (60 in watch.dart)
            // because onGraphChange is provided in middleware.
            return Text('Val: ${x.value}');
          }),
        ),
      );
    });
  });
}
