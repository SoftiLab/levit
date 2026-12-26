/// Isolated scopes and typed overrides for pure Dart Levit tests.
///
/// Re-exports `package:levit/levit.dart` alongside [LevitTestScope] and
/// [LevitTestException].
///
/// ```dart
/// import 'package:test/test.dart';
/// import 'package:levit/testing.dart';
///
/// final counterStore = LevitStore((ref) => ref.own(0.lx));
/// final testScope = LevitTestScope(overrides: [
///   counterStore.overrideWith((ref) => ref.own(10.lx)),
/// ]);
/// addTearDown(testScope.dispose);
/// ```
///
/// @docImport 'package:levit_dart/testing.dart';
library;

export 'package:levit_dart/testing.dart';
export 'levit.dart';
