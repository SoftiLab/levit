import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _Resource extends LevitScopeDisposable {
  _Resource(this.release, {this.fail = false});
  final Future<void> release;
  final bool fail;
  @override
  Future<void> onClose() async {
    await release;
    if (fail) throw StateError('cleanup failure');
  }
}

void main() {
  for (final route in [false, true]) {
    testWidgets(
        'a returned setup future delays the ${route ? 'route' : 'widget'} child',
        (tester) async {
      final gate = Completer<void>();
      final child = Container();
      Future<void> setup(LevitScope scope) => gate.future;
      await tester.pumpWidget(route
          ? LRouteScope(configure: setup, child: child)
          : LScope(configure: setup, child: child));
      final mounted = find.byWidget(child).evaluate().isNotEmpty;
      gate.complete();
      await tester.pumpAndSettle();
      expect(mounted, isFalse);
      expect(find.byWidget(child), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('replacement waits for the pending initializer by default',
      (tester) async {
    final controller = LScopeController();
    final gate = Completer<void>();
    final parent = LevitScope.root('test');
    final opened = <String>[];
    controller.replace(
        parent: parent, name: 'one', initialize: (_) => gate.future);
    final settled = controller.replace(
        parent: parent,
        name: 'two',
        initialize: (scope) {
          opened.add(scope.name);
        });
    await tester.pump(const Duration(minutes: 1));
    expect(opened, isEmpty);
    gate.complete();
    await tester.pump();
    await settled;
    expect(opened, ['two']);
    await controller.dispose();
    await parent.dispose();
  });

  testWidgets('initialization and cleanup share the same replacement deadline',
      (tester) async {
    final gate = Completer<void>();
    final release = Completer<void>();
    final controller =
        LScopeController(replacementTimeout: const Duration(seconds: 5));
    final parent = LevitScope.root('test');
    controller.replace(
        parent: parent,
        name: 'one',
        initialize: (scope) {
          scope.put(() => _Resource(release.future));
          return gate.future;
        });
    controller.replace(parent: parent, name: 'two', initialize: (_) {});
    await tester.pump(const Duration(seconds: 4));
    gate.complete();
    await tester.pump();
    expect(controller.isReady, isFalse);
    await tester.pump(const Duration(seconds: 1));
    final current = controller.scope?.name;
    final error = tester.takeException();
    release.complete();
    await tester.pump();
    await controller.dispose();
    await parent.dispose();
    expect(current, 'two');
    expect(error, isA<TimeoutException>());
  });

  for (final route in [false, true]) {
    testWidgets(
        'switching ${route ? 'route' : 'widget'} scope modes waits for the new dependencies',
        (tester) async {
      final gate = Completer<void>();
      final seen = <int>[];
      Widget child() => Builder(builder: (context) {
            seen.add(context.levit.find<int>());
            return const SizedBox();
          });
      void sync(LevitScope scope) {
        scope.put<int>(() => 1);
      }

      Future<void> configure(LevitScope scope) async {
        await gate.future;
        scope.put<int>(() => 2);
      }

      Widget synchronous() => route
          ? LRouteScope(configure: sync, child: child())
          : LScope(configure: sync, child: child());
      await tester.pumpWidget(synchronous());
      expect(seen, [1]);
      await tester.pumpWidget(route
          ? LRouteScope.async(configure: configure, child: child())
          : LScope.async(configure: configure, child: child()));
      await tester.pump();
      expect(seen, [1]);
      gate.complete();
      await tester.pumpAndSettle();
      expect(seen, [1, 2]);
      await tester.pumpWidget(synchronous());
      await tester.pumpAndSettle();
      expect(seen, [1, 2, 1]);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('scope replacement drains old cleanup and coalesces rapid args', (
    tester,
  ) async {
    final release = Completer<void>();
    final lifecycle = LScopeController();
    final initialized = <int>[];
    Widget build(int id) => LScope(
          lifecycle: lifecycle,
          args: [id],
          configure: (scope) {
            initialized.add(id);
            if (id == 1) scope.put(() => _Resource(release.future));
          },
          loading: (_) =>
              const Text('closing', textDirection: TextDirection.ltr),
          child: Text('ready $id', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    expect(find.text('ready 1'), findsOneWidget);
    await tester.pumpWidget(build(2));
    await tester.pumpWidget(build(3));
    expect(initialized, [1]);
    expect(find.text('closing'), findsOneWidget);
    release.complete();
    await tester.pumpAndSettle();
    expect(initialized, [1, 3]);
    expect(find.text('ready 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await lifecycle.dispose();
  });

  testWidgets('obsolete initialization failure cannot close the replacement', (
    tester,
  ) async {
    final initialize = Completer<void>();
    final lifecycle = LScopeController();
    final scopes = <LevitScope>[];
    Widget build(int id) => LScope.async(
          lifecycle: lifecycle,
          args: [id],
          configure: (scope) async {
            scopes.add(scope);
            if (id == 1) await initialize.future;
          },
          child: const Text('ready', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    await tester.pumpWidget(build(2));
    initialize.completeError(StateError('obsolete'));
    await tester.pumpAndSettle();
    expect(scopes, hasLength(2));
    expect(scopes.first.isDisposed, isTrue);
    expect(scopes.last.isClosing, isFalse);
    expect(find.text('ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await lifecycle.dispose();
  });

  testWidgets('unmount completion includes pending initialization', (
    tester,
  ) async {
    final initialize = Completer<void>();
    final lifecycle = LScopeController();
    await tester.pumpWidget(
      LScope.async(
        lifecycle: lifecycle,
        configure: (_) => initialize.future,
        child: const SizedBox(),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final cleanup = lifecycle.dispose().then((_) => closed = true);
    await tester.pump();
    expect(closed, isFalse);
    initialize.complete();
    await tester.pumpAndSettle();
    await cleanup;
    expect(closed, isTrue);
  });

  testWidgets('a predecessor that fails to close does not block replacement', (
    tester,
  ) async {
    Widget build(int id) => LScope(
          args: [id],
          configure: (scope) =>
              scope.put(() => _Resource(Future<void>.value(), fail: id == 1)),
          child: Text('ready $id', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    for (final id in [2, 3]) {
      await tester.pumpWidget(build(id));
      await tester.pumpAndSettle();
      expect(find.text('ready $id'), findsOneWidget);
      expect(tester.takeException(),
          id == 2 ? isA<LevitDisposalException>() : isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a predecessor that never closes delays replacement only briefly',
      (tester) async {
    final release = Completer<void>();
    final lifecycle =
        LScopeController(replacementTimeout: const Duration(seconds: 5));
    Widget build(int id) => LScope(
          lifecycle: lifecycle,
          args: [id],
          configure: (scope) {
            if (id == 1) {
              scope.put(() => _Resource(release.future, fail: true));
            }
          },
          child: Text('ready $id', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    await tester.pumpWidget(build(2));
    await tester.pump(const Duration(milliseconds: 4900));
    expect(find.text('ready 2'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('ready 2'), findsOneWidget);
    expect(tester.takeException(), isA<TimeoutException>());

    // The predecessor keeps closing, and its outcome is still visible.
    release.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isA<LevitDisposalException>());
    expect(lifecycle.isReady, isTrue);
    await tester.pumpWidget(const SizedBox());
    await lifecycle.dispose();
  });

  testWidgets('an initializer that never finishes delays replacement briefly', (
    tester,
  ) async {
    final hang = Completer<void>();
    final lifecycle =
        LScopeController(replacementTimeout: const Duration(seconds: 5));
    Widget build(int id) => LScope.async(
          lifecycle: lifecycle,
          args: [id],
          configure: (_) => id == 1 ? hang.future : null,
          child: Text('ready $id', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    // Without a pending replacement, initialization may take its time.
    await tester.pump(const Duration(minutes: 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(build(2));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('ready 2'), findsOneWidget);
    expect(tester.takeException(), isA<TimeoutException>());
    hang.complete();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unmount during a replacement waits for the predecessor', (
    tester,
  ) async {
    final release = Completer<void>();
    final lifecycle = LScopeController();
    Widget build(int id) => LScope(
          lifecycle: lifecycle,
          args: [id],
          configure: (scope) => scope.put(() => _Resource(release.future)),
          child: const SizedBox(),
        );
    await tester.pumpWidget(build(1));
    await tester.pumpWidget(build(2));
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final cleanup = lifecycle.dispose().then((_) => closed = true);
    await tester.pump(const Duration(minutes: 1));
    expect(closed, isFalse);
    release.complete();
    await tester.pumpAndSettle();
    await cleanup;
    expect(closed, isTrue);
  });

  testWidgets('replacement waits for cleanup by default', (tester) async {
    final release = Completer<void>();
    final lifecycle = LScopeController();
    Widget build(int id) => LScope(
          lifecycle: lifecycle,
          args: [id],
          configure: (scope) => scope.put(() => _Resource(release.future)),
          child: Text('ready $id', textDirection: TextDirection.ltr),
        );
    await tester.pumpWidget(build(1));
    await tester.pumpWidget(build(2));
    await tester.pump(const Duration(hours: 1));
    expect(find.text('ready 2'), findsNothing);
    release.complete();
    await tester.pumpAndSettle();
    expect(find.text('ready 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await lifecycle.dispose();
    expect(
      () => LScopeController(replacementTimeout: const Duration(seconds: -1)),
      throwsArgumentError,
    );
  });

  testWidgets('retry reopens a scope whose initialization was reported', (
    tester,
  ) async {
    final lifecycle = LScopeController();
    var fail = true;
    await tester.pumpWidget(
      LScope(
        lifecycle: lifecycle,
        configure: (_) {
          if (fail) throw StateError('offline');
        },
        child: const Text('ready', textDirection: TextDirection.ltr),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unable to open this screen.'), findsOneWidget);
    expect(tester.takeException(), isStateError);
    expect(lifecycle.stackTrace, isNotNull);
    fail = false;
    await lifecycle.retry();
    await tester.pumpAndSettle();
    expect(find.text('ready'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await lifecycle.dispose();
  });
}
