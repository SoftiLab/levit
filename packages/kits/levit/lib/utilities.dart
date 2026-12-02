/// Optional pure Dart utilities for keyed queries, managed loops, and timers.
///
/// Re-exports `package:levit_dart/utilities.dart` alongside the `levit` kit:
/// * Keyed async queries: [LevitAsyncMap], [LevitAsyncMapEntry], and the
///   `lxAsyncMap` shorthands on [LevitControllerAsyncMapExtension] and
///   [LevitRefAsyncMapExtension].
/// * Managed loops: [LevitLoopEngine], [LevitLoopService], and
///   [LevitLoopMixin].
/// * Timers and countdowns: [LevitTimeMixin] and [LevitCountdown].
///
/// ```dart
/// import 'package:levit/levit.dart';
/// import 'package:levit/utilities.dart';
///
/// class SearchController extends LevitController with LevitTimeMixin {
///   late final results = lxAsyncMap<String, String>(
///     (query, ctx) async => 'Results for $query',
///   );
/// }
/// ```
///
/// @docImport 'package:levit_dart/utilities.dart';
library;

export 'package:levit_dart/utilities.dart';
