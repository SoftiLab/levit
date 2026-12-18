/// Enable `levit_lints` in your project's root `analysis_options.yaml`:
///
/// ```yaml
/// plugins:
///   levit_lints:
///     version: ^0.3.0
///     diagnostics:
///       await_levit_lifecycle: true
///       avoid_global_levit_in_widgets: true
///       discarded_levit_future: true
///       must_call_super_levit_lifecycle: true
///       unowned_levit_resource: true
///       avoid_late_lx_worker: true
///       avoid_plain_lx_status_fields: true
///       avoid_preconstructed_levit_put: true
///       avoid_void_levit_put: true
///       avoid_redundant_outer_lwatch: true
///       avoid_unscoped_overlay: true
///       avoid_inline_reactive_in_builder: true
/// ```
///
/// Then run `dart analyze --fatal-infos` or `flutter analyze` to enforce
/// ownership, lifecycle, and Flutter scoping diagnostics across your codebase.
/// In a `State` with `LevitStateMixin`, use `late final local = own(0.lx)`
/// for a new reactive. A field such as `late final count = widget.controller.count`
/// borrows the controller's reactive and leaves disposal to the controller.
void main() {
  // This package is a native Dart analyzer plugin; see README.md for rule details.
}
