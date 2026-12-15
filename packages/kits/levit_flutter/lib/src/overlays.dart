// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

/// Shows a [Dialog] via [showDialog] that keeps access to the nearest Levit
/// scope from [context].
///
/// Wraps the dialog content with [LScope.capture] so `context.levit.find` still
/// resolves page- or app-local dependencies inside the overlay route. All
/// optional parameters are forwarded directly to Flutter's [showDialog].
///
/// Note: [LScope.capture] borrows the nearest scope without extending its
/// lifetime. If the originating route or scope widget unmounts while a
/// root-navigator dialog remains open, the captured scope still disposes.
///
/// The returned future completes when the dialog is popped, while its exit
/// transition is still running and its content is still mounted. Pass
/// [awaitRemoval] `true` to complete only after the dialog has left the tree,
/// for example before replacing a scope that the dialog content still reads.
/// The value is the same in both cases. If the dialog is removed before its
/// first build, the future completes at pop time. Waiting never extends the
/// captured scope's lifetime. If the navigator itself is disposed while the
/// dialog is open, the future never completes, as with [showDialog].
///
/// ```dart
/// final year = await showLevitDialog<int>(
///   context: context,
///   awaitRemoval: true,
///   builder: (dialogContext) => const SchoolYearPicker(),
/// );
/// if (year != null) await workspace.switchTo(year); // The dialog is gone.
/// ```
///
/// ```dart
/// final confirmed = await showLevitDialog<bool>(
///   context: context,
///   builder: (dialogContext) {
///     final controller = dialogContext.levit.find<EditorController>();
///     return AlertDialog(
///       title: Text('Discard ${controller.draftName()}?'),
///       actions: [
///         TextButton(
///           onPressed: () => Navigator.of(dialogContext).pop(true),
///           child: const Text('Discard'),
///         ),
///       ],
///     );
///   },
/// );
/// ```
///
/// {@category Flutter Widgets & Interop}
Future<T?> showLevitDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
  bool awaitRemoval = false,
}) {
  final probe = awaitRemoval ? _RouteProbe() : null;
  final captured = _captureContent(context, builder, probe);
  final shown = showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    builder: (_) => captured,
  );
  return probe == null ? shown : _afterRemoval(shown, probe);
}

/// Shows a modal bottom sheet via [showModalBottomSheet] that keeps access to
/// the nearest Levit scope from [context].
///
/// Wraps the sheet content with [LScope.capture] so `context.levit.find` still
/// resolves page- or app-local dependencies inside the overlay route. All
/// optional parameters are forwarded directly to Flutter's
/// [showModalBottomSheet].
///
/// Note: [LScope.capture] borrows the nearest scope without extending its
/// lifetime. If the originating route or scope widget unmounts while the sheet
/// remains open, the captured scope still disposes.
///
/// The returned future completes when the sheet is popped, while its exit
/// transition is still running and its content is still mounted. Pass
/// [awaitRemoval] `true` to complete only after the sheet has left the tree.
/// The value is the same in both cases. If the sheet is removed before its
/// first build, the future completes at pop time. Waiting never extends the
/// captured scope's lifetime. If the navigator itself is disposed while the
/// sheet is open, the future never completes, as with [showModalBottomSheet].
///
/// ```dart
/// await showLevitModalBottomSheet<void>(
///   context: context,
///   builder: (sheetContext) {
///     final filter = sheetContext.levit.find<FilterController>();
///     return FilterSheet(controller: filter);
///   },
/// );
/// ```
///
/// {@category Flutter Widgets & Interop}
Future<T?> showLevitModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio = 9.0 / 16.0,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  bool awaitRemoval = false,
}) {
  final probe = awaitRemoval ? _RouteProbe() : null;
  final captured = _captureContent(context, builder, probe);
  final shown = showModalBottomSheet<T>(
    context: context,
    backgroundColor: backgroundColor,
    barrierLabel: barrierLabel,
    elevation: elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    barrierColor: barrierColor,
    isScrollControlled: isScrollControlled,
    scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    anchorPoint: anchorPoint,
    builder: (_) => captured,
  );
  return probe == null ? shown : _afterRemoval(shown, probe);
}

/// Holds the overlay route once its content first builds.
final class _RouteProbe {
  ModalRoute<Object?>? route;
}

/// Wraps [builder] in [LScope.capture]. With a [probe], an outer [Builder]
/// records the enclosing route and returns the same captured child, so route
/// status changes do not rebuild the caller's content.
Widget _captureContent(
  BuildContext context,
  WidgetBuilder builder,
  _RouteProbe? probe,
) {
  final captured = LScope.capture(context, child: Builder(builder: builder));
  if (probe == null) return captured;
  return Builder(
    builder: (routeContext) {
      probe.route ??= ModalRoute.of(routeContext);
      return captured;
    },
  );
}

/// Completes with the popped value once the probed route has been removed.
///
/// [TransitionRoute.completed] completes after the exit transition removes the
/// route's overlay entries. A route torn down with its navigator never pops,
/// so, as with [showDialog] itself, [shown] then stays pending.
Future<T?> _afterRemoval<T>(Future<T?> shown, _RouteProbe probe) async {
  final result = await shown;
  await probe.route?.completed;
  return result;
}
