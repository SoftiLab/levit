/// Native analyzer plugin entry point for `levit_lints`.
///
/// The Dart analysis server discovers this library and its top-level [plugin]
/// instance automatically when `levit_lints` is configured under `plugins:` in
/// a workspace's root `analysis_options.yaml`.
library;

import 'dart:async';

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:levit_lints/src/rules.dart';

/// Top-level plugin entry point discovered by the Dart analysis server.
///
/// {@category Plugin}
final plugin = LevitLintsPlugin();

/// Native Dart analyzer plugin registering all Levit diagnostics.
///
/// Registers twelve rules when loaded by the analysis server:
/// - [AvoidLateLxWorker] (`avoid_late_lx_worker`)
/// - [AvoidPlainLxStatusFields] (`avoid_plain_lx_status_fields`)
/// - [AvoidPreconstructedLevitPut] (`avoid_preconstructed_levit_put`)
/// - [AvoidVoidLevitPut] (`avoid_void_levit_put`)
/// - [MustCallSuperLevitLifecycle] (`must_call_super_levit_lifecycle`)
/// - [UnownedLevitResource] (`unowned_levit_resource`)
/// - [AwaitLevitLifecycle] (`await_levit_lifecycle`)
/// - [AvoidGlobalLevitInWidgets] (`avoid_global_levit_in_widgets`)
/// - [DiscardedLevitFuture] (`discarded_levit_future`)
/// - [AvoidRedundantOuterLWatch] (`avoid_redundant_outer_lwatch`)
/// - [AvoidUnscopedOverlay] (`avoid_unscoped_overlay`)
/// - [AvoidInlineReactiveInBuilder] (`avoid_inline_reactive_in_builder`)
///
/// Individual diagnostics are toggled under `plugins.levit_lints.diagnostics`
/// in the consuming project's root `analysis_options.yaml`.
///
/// {@category Plugin}
class LevitLintsPlugin extends Plugin {
  @override
  String get name => 'Levit lints';

  /// Starts the plugin for the current analysis context.
  @override
  FutureOr<void> start() => super.start();

  @override
  void register(PluginRegistry registry) {
    registry
      ..registerLintRule(AvoidLateLxWorker())
      ..registerLintRule(AvoidPlainLxStatusFields())
      ..registerLintRule(AvoidPreconstructedLevitPut())
      ..registerLintRule(AvoidVoidLevitPut())
      ..registerLintRule(MustCallSuperLevitLifecycle())
      ..registerLintRule(UnownedLevitResource())
      ..registerLintRule(AwaitLevitLifecycle())
      ..registerLintRule(AvoidGlobalLevitInWidgets())
      ..registerLintRule(DiscardedLevitFuture())
      ..registerLintRule(AvoidRedundantOuterLWatch())
      ..registerLintRule(AvoidUnscopedOverlay())
      ..registerLintRule(AvoidInlineReactiveInBuilder());
  }
}
