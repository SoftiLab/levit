// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  testWidgets(
    'LAsyncView.store renders the resolved asynchronous store value',
    (tester) async {
      final state = LevitAsyncStore((ref) async => 'hello');
      await tester.pumpWidget(
        MaterialApp(
          home: LAsyncView.store(
            state,
            builder: (context, value) => Text(value),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('hello'), findsOneWidget);
    },
  );
  testWidgets('LAsyncView error handling and build helpers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LAsyncView<String>(
          resolver: (context) async => throw Exception('View Error'),
          builder: (context, value) => Text(value),
          error: (context, err) => Text('Custom Error: $err'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Custom Error'), findsOneWidget);
    expect(tester.takeException(), isException);
  });
  testWidgets('LAsyncView didUpdateWidget', (tester) async {
    final resolver1 = (BuildContext c) async => 'val1';
    final resolver2 = (BuildContext c) async => 'val2';
    await tester.pumpWidget(
      MaterialApp(
        home: LAsyncView<String>(
          resolver: resolver1,
          args: const [1],
          builder: (context, value) => Text(value),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('val1'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: LAsyncView<String>(
          resolver: resolver2,
          args: const [2],
          builder: (context, value) => Text(value),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('val2'), findsOneWidget);
  });
  testWidgets('LScopedView.store renders the scoped store value', (
    tester,
  ) async {
    final state = LevitStore((ref) => 'scoped_val');
    await tester.pumpWidget(
      MaterialApp(
        home: LScopedView.store(
          state,
          builder: (context, value) => Text(value),
        ),
      ),
    );
    expect(find.text('scoped_val'), findsOneWidget);
  });
  testWidgets(
    'LView.store resolves its store after asynchronous scope initialization',
    (tester) async {
      final state = LevitStore((ref) => 'async_scoped_val');
      await tester.pumpWidget(
        MaterialApp(
          home: LAsyncScope(
            configure: (_) async {},
            child: LView.store(state, builder: (context, value) => Text(value)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('async_scoped_val'), findsOneWidget);
    },
  );
  testWidgets('LWatchStatus lifecycle and context', (tester) async {
    final rx = LxIdle<String>().lx;
    Levit.enableAutoLinking();
    await tester.pumpWidget(
      MaterialApp(
        home: LStatusBuilder<String>(
          rx,
          onSuccess: (data) => Text('Data: $data'),
          onIdle: (status) => const Text('Idle'),
        ),
      ),
    );
    expect(find.text('Idle'), findsOneWidget);
  });
  testWidgets('LAsyncView autoWatch: false', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LAsyncView<String>(
          resolver: (context) async => 'no-watch',
          builder: (context, value) => Text(value),
          autoWatch: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('no-watch'), findsOneWidget);
  });
  testWidgets('LevitBuildContextExtensions global fallback', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            context.levit.findOrNullAsync<String>();
            context.levit.isRegistered<String>();
            context.levit.isInstantiated<String>();
            context.levit.put(() => 'global');
            context.levit.lazyPutAsync(() async => 'global_async');
            final state = LevitStore((ref) => 1);
            context.levit.findStore(state);
            context.levit.isStoreRegistered(state);
            context.levit.isStoreInstantiated(state);
            return const SizedBox();
          },
        ),
      ),
    );
  });
}
