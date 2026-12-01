// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _TestService {}

class _UpdateableScopedView extends StatelessWidget {
  final String tag;
  const _UpdateableScopedView({super.key, required this.tag});
  @override
  Widget build(BuildContext context) {
    return LScopedView<_TestService>(
      configure: (s) => s.put<_TestService>(() => _TestService(), tag: tag),
      resolver: (context) => context.levit.find<_TestService>(tag: tag),
      args: [tag],
      builder: (context, controller) => Text('Tag: $tag'),
    );
  }
}

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('Context registration and lookup', () {
    testWidgets(
        'nested scopes share ancestor services and own local registrations',
        (tester) async {
      final shared = _TestService();
      final local = _TestService();
      late LevitScope parent;
      await tester.pumpWidget(LScope(
        configure: (scope) {
          parent = scope;
          scope.put<_TestService>(() => shared);
        },
        child: LScope(
          configure: (scope) =>
              scope.put<_TestService>(() => local, tag: 'local'),
          child: Builder(builder: (context) {
            expect(context.levit.find<_TestService>(), same(shared));
            expect(context.levit.find<_TestService>(tag: 'local'), same(local));
            return const SizedBox();
          }),
        ),
      ));
      expect(parent.findOrNull<_TestService>(tag: 'local'), isNull);
      expect(Levit.findOrNull<_TestService>(), isNull);
    });
    testWidgets('lazyPutAsync returns a finder function', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            configure: (s) => s.put<String>(() => 'dummy'),
            child: Builder(
              builder: (context) {
                final finder = context.levit.lazyPutAsync<_TestService>(
                  () async => _TestService(),
                );
                return TextButton(
                  onPressed: () async {
                    await finder();
                  },
                  child: const Text('Find'),
                );
              },
            ),
          ),
        ),
      );
    });
  });

  group('LView resolution in a scope', () {
    testWidgets('LView in Scope', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            configure: (s) => s.put<_TestService>(() => _TestService()),
            child: LView<_TestService>(
              resolver: (context) => context.levit.find<_TestService>(),
              builder: (context, controller) => const Text('Controller Found'),
            ),
          ),
        ),
      );
    });
  });

  group('LWatch subscription cleanup', () {
    testWidgets('LWatch cleans up subscriptions', (tester) async {
      final notifier = 0.lx;
      final toggle = true.lx;
      await tester.pumpWidget(
        MaterialApp(
          home: LWatch(
            () => toggle.value
                ? Text('Value: ${notifier.value}')
                : const Text('Value: Clean'),
          ),
        ),
      );
      toggle.value = false;
      await tester.pump();
    });
  });

  group('Scoped view updates and asynchronous loading', () {
    testWidgets('LScopedView updates correctly', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(home: _UpdateableScopedView(key: key, tag: '1')),
      );
      expect(find.text('Tag: 1'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(home: _UpdateableScopedView(key: key, tag: '2')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tag: 2'), findsOneWidget);
    });
    testWidgets('LScopedView.async handles loading and resolution', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: LScope(
              configure: (s) {
                s.lazyPutAsync<_TestService>(() async {
                  await Future.delayed(const Duration(milliseconds: 100));
                  return _TestService();
                });
              },
              child: LAsyncView<_TestService>(
                resolver: (context) => context.levit.findAsync<_TestService>(),
                loading: (context) => const Text('Loading...'),
                builder: (context, controller) => const Text('Resolved'),
              ),
            ),
          ),
        );
        expect(find.text('Loading...'), findsOneWidget);
        await Future.delayed(const Duration(milliseconds: 150));
        await tester.pump();
        expect(find.text('Resolved'), findsOneWidget);
      });
    });
  });
}
