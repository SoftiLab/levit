/// Isolated scopes, lifecycle helpers, and typed overrides for Flutter Levit
/// tests.
///
/// Re-exports `package:levit_flutter/levit_flutter.dart` alongside
/// [LevitTestScope], [LevitTestException], and [closeScopeLifecycleInTest].
/// Constructing [LevitTestScope] automatically calls
/// [LevitFlutter.ensureInitialized], so controllers owning Flutter
/// `ChangeNotifier` resources dispose cleanly even in non-widget tests.
///
/// ```dart
/// import 'package:flutter_test/flutter_test.dart';
/// import 'package:levit_flutter/testing.dart';
///
/// final counterStore = LevitStore((ref) => ref.own(0.lx));
/// final testScope = LevitTestScope(overrides: [
///   counterStore.overrideWith((ref) => ref.own(1.lx)),
/// ]);
/// addTearDown(testScope.dispose);
/// ```
///
/// @docImport 'package:levit_dart/testing.dart';
library;

import 'package:levit_dart/testing.dart' as dart_testing;
import 'levit_flutter.dart';

export 'package:levit_dart/testing.dart' hide LevitTestScope;
export 'levit_flutter.dart';

/// Isolated Flutter test scope that ensures Flutter resource adapters and
/// default auto-linking are initialized before creating the root scope.
///
/// {@category Testing}
final class LevitTestScope extends dart_testing.LevitTestScope {
  /// Creates an isolated root scope named [name] and applies [overrides].
  factory LevitTestScope({
    String name = 'test',
    Iterable<LevitOverride> overrides = const [],
  }) {
    LevitFlutter.ensureInitialized();
    return LevitTestScope._(name: name, overrides: overrides);
  }

  LevitTestScope._({super.name, super.overrides});
}

/// Disposes [lifecycle] cleanly inside Flutter's `testWidgets` (`FakeAsync`)
/// when owned resources await `StreamSubscription.cancel()` or other futures
/// that complete outside the `FakeAsync` microtask queue.
///
/// If [LScopeController.dispose] throws, the error and original
/// [StackTrace] are rethrown after the pump loop finishes.
///
/// Pass `tester.pump` and `tester.runAsync` from a `WidgetTester`:
///
/// ```dart
/// import 'package:flutter/widgets.dart';
/// import 'package:levit_flutter/testing.dart';
///
/// await tester.pumpWidget(const SizedBox.shrink());
/// await closeScopeLifecycleInTest(
///   lifecycle,
///   pump: tester.pump,
///   runAsync: tester.runAsync,
/// );
/// ```
///
/// {@category Testing}
Future<void> closeScopeLifecycleInTest(
  LScopeController lifecycle, {
  required Future<void> Function() pump,
  required Future<void> Function(Future<void> Function() callback) runAsync,
}) async {
  var done = false;
  Object? closeError;
  StackTrace? closeStack;
  final closing = lifecycle.dispose().then<void>(
    (_) {
      done = true;
    },
    onError: (Object error, StackTrace stack) {
      closeError = error;
      closeStack = stack;
      done = true;
    },
  );
  while (!done) {
    await runAsync(() => Future<void>.delayed(Duration.zero));
    await pump();
  }
  await closing;
  if (closeError != null) {
    Error.throwWithStackTrace(closeError!, closeStack!);
  }
}
