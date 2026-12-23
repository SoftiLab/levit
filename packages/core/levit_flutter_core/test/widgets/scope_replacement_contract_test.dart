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
  testWidgets('scope replacement drains old cleanup and coalesces rapid args', (
    tester,
  ) async {
    final release = Completer<void>();
    final lifecycle = LevitScopeLifecycleController();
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
    await lifecycle.close();
  });

  testWidgets('obsolete initialization failure cannot close the replacement', (
    tester,
  ) async {
    final initialize = Completer<void>();
    final lifecycle = LevitScopeLifecycleController();
    final scopes = <LevitScope>[];
    Widget build(int id) => LAsyncScope(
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
    await lifecycle.close();
  });

  testWidgets('unmount completion includes pending initialization', (
    tester,
  ) async {
    final initialize = Completer<void>();
    final lifecycle = LevitScopeLifecycleController();
    await tester.pumpWidget(
      LAsyncScope(
        lifecycle: lifecycle,
        configure: (_) => initialize.future,
        child: const SizedBox(),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final cleanup = lifecycle.close().then((_) => closed = true);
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
    final lifecycle = LevitScopeLifecycleController();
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
    await lifecycle.close();
  });

  testWidgets('an initializer that never finishes delays replacement briefly', (
    tester,
  ) async {
    final hang = Completer<void>();
    Widget build(int id) => LAsyncScope(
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
    final lifecycle = LevitScopeLifecycleController();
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
    final cleanup = lifecycle.close().then((_) => closed = true);
    await tester.pump(const Duration(minutes: 1));
    expect(closed, isFalse);
    release.complete();
    await tester.pumpAndSettle();
    await cleanup;
    expect(closed, isTrue);
  });

  testWidgets('a replacement can wait without a limit', (tester) async {
    final release = Completer<void>();
    final lifecycle = LevitScopeLifecycleController(replacementTimeout: null);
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
    await lifecycle.close();
    expect(
      () => LevitScopeLifecycleController(
          replacementTimeout: const Duration(seconds: -1)),
      throwsArgumentError,
    );
  });

  testWidgets('retry reopens a scope whose initialization was reported', (
    tester,
  ) async {
    final lifecycle = LevitScopeLifecycleController();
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
    await lifecycle.close();
  });
}
