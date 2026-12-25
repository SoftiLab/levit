import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import '../helpers.dart';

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

  group('Context registration, store lookup, and scoped updates', () {
    testWidgets(
      'nested scopes share ancestor services and own local registrations',
      (tester) async {
        final shared = _TestService();
        final local = _TestService();
        late LevitScope parent;
        await tester.pumpWidget(
          LScope(
            configure: (scope) {
              parent = scope;
              scope.put<_TestService>(() => shared);
            },
            child: LScope(
              configure: (scope) =>
                  scope.put<_TestService>(() => local, tag: 'local'),
              child: Builder(
                builder: (context) {
                  expect(context.levit.find<_TestService>(), same(shared));
                  expect(
                    context.levit.find<_TestService>(tag: 'local'),
                    same(local),
                  );
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        expect(parent.findOrNull<_TestService>(tag: 'local'), isNull);
        expect(Levit.findOrNull<_TestService>(), isNull);
      },
    );

    testWidgets('context.levit.lazyPut works both globally and inside LScope', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              context.levit.lazyPut(() => TestController()..count = 11);
              return Text(
                'Count: ${context.levit.find<TestController>().count}',
              );
            },
          ),
        ),
      );
      expect(find.text('Count: 11'), findsOneWidget);

      await Levit.reset(force: true);
      await tester.pumpWidget(
        LScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                context.levit.lazyPut(() => TestController()..count = 22);
                return Text(
                  'Count: ${context.levit.find<TestController>().count}',
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('Count: 22'), findsOneWidget);
    });

    testWidgets('context.levit.lazyPutAsync returns a working finder function',
        (
      tester,
    ) async {
      _TestService? resolved;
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
                    resolved = await finder();
                  },
                  child: const Text('Find'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Find'));
      await tester.pumpAndSettle();
      expect(resolved, isNotNull);
    });

    testWidgets('typed store access uses the nearest scope and local overrides',
        (
      tester,
    ) async {
      final first = LevitStore((_) => 7);
      final second = LevitStore((_) => 9);
      final remote = LevitAsyncStore((_) async => 42);
      late LevitScope parent;
      final outer = LevitScopeLifecycleController();
      final lifecycle = LevitScopeLifecycleController();
      late Future<int> resolved;
      late Future<int> resolvedSync;
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            lifecycle: outer,
            configure: (scope) {
              parent = scope;
              first.findIn(scope);
            },
            child: LScope(
              lifecycle: lifecycle,
              configure: (scope) => scope.applyOverrides([
                first.overrideWith((_) => 11),
                remote.overrideWith((_) async => 88),
              ]),
              child: Builder(
                builder: (context) {
                  expect(context.levit.isAsyncStoreRegistered(remote), isTrue);
                  expect(
                    context.levit.isAsyncStoreInstantiated(remote),
                    isFalse,
                  );
                  expect(context.levit.findStore(first, tag: 'same'), 7);
                  expect(context.levit.findStore(second, tag: 'same'), 9);
                  expect(context.levit.findStore(first), 11);
                  resolved = context.levit.findAsyncStore(
                    remote,
                    localOnly: true,
                  );
                  resolvedSync = Future.value(context.levit.findStore(second));
                  expect(context.levit.isStoreRegistered(first), isTrue);
                  expect(context.levit.isStoreInstantiated(first), isTrue);
                  expect(
                    context.levit.isAsyncStoreInstantiated(remote),
                    isTrue,
                  );
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      expect(await resolved, 88);
      expect(await resolvedSync, 9);
      expect(first.findIn(parent), 7);
      await tester.pumpWidget(const SizedBox());
      await lifecycle.closed;
      await outer.closed;
    });

    testWidgets('LView resolves dependency from enclosing LScope', (
      tester,
    ) async {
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
      expect(find.text('Controller Found'), findsOneWidget);
    });

    testWidgets(
        'LScopedView updates when args change and LAsyncView resolves deterministically',
        (
      tester,
    ) async {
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

      final completer = Completer<_TestService>();
      await tester.pumpWidget(
        MaterialApp(
          home: LScope(
            configure: (s) => s.lazyPutAsync<_TestService>(
              () => completer.future,
            ),
            child: LAsyncView<_TestService>(
              resolver: (context) => context.levit.findAsync<_TestService>(),
              loading: (context) => const Text('Loading...'),
              builder: (context, controller) => const Text('Resolved'),
            ),
          ),
        ),
      );
      expect(find.text('Loading...'), findsOneWidget);
      completer.complete(_TestService());
      await tester.pumpAndSettle();
      expect(find.text('Resolved'), findsOneWidget);
    });
  });
}
