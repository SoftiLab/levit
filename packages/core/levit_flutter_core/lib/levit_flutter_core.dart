/// Flutter bindings for the Levit runtime.
///
/// This package maps Levit scope and reactive semantics to Flutter widget
/// lifecycle boundaries and rebuild mechanics.
///
/// It owns the Flutter binding layer and re-exports
/// `package:levit_dart_core/levit_dart_core.dart` for convenience. The
/// Dart-side composition APIs still belong to `levit_dart_core`.
///
/// ### Core widgets & bindings
/// * [LScope] / [LScope.async]: Create widget-owned scopes with deterministic
///   cleanup (coordinated via [LScopeController]).
/// * [LScope.capture]: Re-provide the nearest scope to dialogs and overlays
///   that are no longer descendants of the original subtree.
/// * [LRouteScope] / [LRouteScope.async]: Bind a scope to the current
///   [ModalRoute] and expose [LRouteVisibility] as reactive state.
/// * [LView] / [LView.async]: Consume dependencies from an existing scope.
/// * [LScopedView]: Create a child scope and resolve a synchronous dependency
///   in one widget (for async scopes or async lookups, compose [LScope] /
///   [LScope.async] with [LView] / [LView.async]).
/// * [LevitContext] (`context.levit`): Read-only lookup of dependencies and
///   stores from the nearest widget scope.
/// * [LWatch]: The primary reactive rebuild boundary, including explicit
///   [LWatch.value], local derived [LWatch.select], and [LxStatus]-aware
///   [LWatch.status] variants.
/// * [LLocalState]: Create and own ephemeral reactive state for a subtree,
///   without a scope or controller.
/// * [LevitStateMixin]: Add `own(...)` and `lx*` shorthands to an ordinary
///   Flutter [State], released on `dispose`.
/// * [LevitValueListenable] (`asValueListenable()` and `lxValueListenable(...)`):
///   Borrowing [ValueListenable] adapter for Flutter APIs.
/// * [LevitFlutter]: Idempotent Flutter binding initialization (registers
///   automatic `ChangeNotifier` and `AnimationController` disposal with
///   `own(...)`).
library;

import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

export 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';

part 'src/flutter_bindings.dart';
part 'src/scope_provider.dart';
part 'src/scope.dart';
part 'src/scope_lifecycle.dart';
part 'src/levit_provider.dart';
part 'src/route_scope.dart';
part 'src/view.dart';
part 'src/watch.dart';
part 'src/builder.dart';
part 'src/scoped_view.dart';
part 'src/value_listenable.dart';
part 'src/state_mixin.dart';
part 'src/state_builder.dart';
