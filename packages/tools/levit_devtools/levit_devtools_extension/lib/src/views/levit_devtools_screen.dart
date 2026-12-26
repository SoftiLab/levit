// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../client/devtools_client.dart';
import '../controller/diagnostics_controller.dart';
import '../controller/explorer_controller.dart';
import '../controller/inspector_navigation_controller.dart';
import '../controller/inspector_scope.dart';
import '../controller/inspector_session_controller.dart';
import '../controller/tasks_controller.dart';
import '../controller/timeline_controller.dart';
import 'diagnostics_view.dart';
import 'explorer_view.dart';
import 'inspection_view.dart';
import 'inspector_widgets.dart';
import 'task_tree_view.dart';
import 'timeline_view.dart';

/// Main Flutter DevTools screen for inspecting a live Levit application.
///
/// Owns a dedicated [LScope] hosting the focused inspector controllers and
/// `inspectorPreferencesStore`. When [client] is omitted, resolves
/// [LevitDevToolsClient] from the enclosing [LScope].
class LevitDevToolsScreen extends StatelessWidget {
  /// Optional explicit transport client; falls back to DI resolution.
  final LevitDevToolsClient? client;

  /// Creates the Levit DevTools inspector screen.
  const LevitDevToolsScreen({
    super.key,
    this.client,
  });

  @override
  Widget build(BuildContext context) {
    return LScope(
      name: 'levit_devtools',
      configure: (scope) => configureInspectorScope(scope, client: client),
      child: const _LevitDevToolsShell(),
    );
  }
}

class _LevitDevToolsShell extends StatelessWidget {
  const _LevitDevToolsShell();

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final navigation = context.levit.find<InspectorNavigationController>();
    final explorer = context.levit.find<ExplorerController>();
    final timeline = context.levit.find<TimelineController>();

    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = ColorScheme.fromSeed(
      seedColor: const Color(0xff499b77),
      brightness: dark ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: dark ? const Color(0xff89e6bc) : const Color(0xff186546),
      surface: dark ? const Color(0xff121519) : const Color(0xfffafbfc),
      surfaceContainerLow:
          dark ? const Color(0xff191d21) : const Color(0xfff1f4f5),
    );

    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: palette,
        scaffoldBackgroundColor: palette.surface,
        dividerColor: dark ? const Color(0xff343b42) : const Color(0xffd5dce0),
        visualDensity: VisualDensity.compact,
      ),
      child: Scaffold(
        endDrawer: Drawer(
          width: 420,
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Watches',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: 'Close watches',
                          onPressed: Scaffold.of(context).closeEndDrawer,
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                const Expanded(child: WatchHistory()),
              ],
            ),
          ),
        ),
        body: Builder(
          builder: (bodyContext) => Focus(
            includeSemantics: false,
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent ||
                  event.logicalKey != LogicalKeyboardKey.slash ||
                  !session.attached.value ||
                  Scaffold.of(bodyContext).isEndDrawerOpen) {
                return KeyEventResult.ignored;
              }
              final focus = FocusManager.instance.primaryFocus?.context;
              if (focus?.findAncestorWidgetOfExactType<EditableText>() !=
                  null) {
                return KeyEventResult.ignored;
              }
              if (navigation.activeTabIndex.value == 3) {
                timeline.focusSearch();
              } else {
                explorer.focusSearch();
              }
              return KeyEventResult.handled;
            },
            child: Column(
              children: [
                const _HeaderToolbar(),
                const Divider(height: 1),
                Expanded(
                  child: LWatch.value<bool>(
                    session.attached,
                    (attached) => !attached
                        ? const _UnattachedEmptyState()
                        : Column(
                            children: [
                              const _AttachedErrorBanner(),
                              const _InspectorTabBar(),
                              const Divider(height: 1),
                              Expanded(
                                child: LWatch.value<int>(
                                  navigation.activeTabIndex,
                                  (tabIndex) => switch (tabIndex) {
                                    1 => const TaskTreeView(),
                                    2 => const DiagnosticsView(),
                                    3 => const TimelineView(),
                                    _ => const ExplorerView(),
                                  },
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachedErrorBanner extends StatelessWidget {
  const _AttachedErrorBanner();

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final colors = Theme.of(context).colorScheme;
    return LWatch.value<String?>(
      session.errorMessage,
      (error) {
        if (error == null) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          color: colors.errorContainer.withAlpha(110),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 16, color: colors.error),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Refresh error: $error',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: colors.error),
                ),
              ),
              IconButton(
                tooltip: 'Dismiss error',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 16, color: colors.error),
                onPressed: session.dismissError,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InspectorTabBar extends StatelessWidget {
  const _InspectorTabBar();

  static const tabs = ['State Explorer', 'Tasks', 'Diagnostics', 'Timeline'];

  @override
  Widget build(BuildContext context) {
    final navigation = context.levit.find<InspectorNavigationController>();
    final tasks = context.levit.find<TasksController>();
    final diagnostics = context.levit.find<DiagnosticsController>();
    final timeline = context.levit.find<TimelineController>();
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerLow,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: LWatch.value<int>(
            navigation.activeTabIndex,
            (index) => Row(
              children: [
                for (var i = 0; i < tabs.length; i++)
                  Semantics(
                    selected: index == i,
                    button: true,
                    child: InkWell(
                      onTap: () => navigation.selectTab(i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              width: 2,
                              color: index == i
                                  ? colors.primary
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              tabs[i],
                              style: TextStyle(
                                color: index == i
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (i == 1)
                              LWatch(() {
                                final running = tasks.runningCount;
                                if (running == 0) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: StatusPill(
                                    '$running',
                                    color: colors.primary,
                                  ),
                                );
                              }),
                            if (i == 2)
                              LWatch(() {
                                final count = diagnostics.findingsCount;
                                if (count == 0) {
                                  return const SizedBox.shrink();
                                }
                                final color = diagnostics.hasErrorFindings
                                    ? colors.error
                                    : warningColor(context);
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: StatusPill('$count', color: color),
                                );
                              }),
                            if (i == 3)
                              LWatch(() {
                                final count = timeline.retainedCount;
                                if (count == 0) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: StatusPill(
                                    '$count',
                                    color: colors.onSurfaceVariant,
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderToolbar extends StatelessWidget {
  const _HeaderToolbar();

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final navigation = context.levit.find<InspectorNavigationController>();
    final diagnostics = context.levit.find<DiagnosticsController>();
    final colors = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.hub_outlined, color: colors.primary, size: 20),
              const SizedBox(width: 8),
              const Text(
                'Levit',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.7,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'DevTools',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
          LWatch.value<bool>(
            session.attached,
            (connected) => Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                LWatch(() {
                  final paused = session.paused();
                  final sessionId = session.sessionId;
                  final statusColor = !connected
                      ? colors.error
                      : (paused ? warningColor(context) : colors.primary);
                  return Tooltip(
                    message: sessionId ?? 'No connected session',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusDot(statusColor),
                        const SizedBox(width: 6),
                        Text(
                          connected
                              ? (paused ? 'Paused' : 'Connected (Read-Only)')
                              : 'Not Attached',
                          style: TextStyle(color: statusColor),
                        ),
                      ],
                    ),
                  );
                }),
                if (connected) ...[
                  LWatch.value<int>(
                    session.droppedEvents,
                    (dropped) => dropped == 0
                        ? const SizedBox.shrink()
                        : Tooltip(
                            message:
                                '$dropped events dropped by target monitor buffer',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: StatusPill(
                                '$dropped dropped',
                                color: warningColor(context),
                              ),
                            ),
                          ),
                  ),
                  LWatch(() {
                    final count = session.watchCount;
                    return OutlinedButton.icon(
                      onPressed: Scaffold.of(context).openEndDrawer,
                      icon: const Icon(Icons.visibility_outlined, size: 16),
                      label: Text(count == 0 ? 'Watches' : 'Watches ($count)'),
                    );
                  }),
                  LWatch(() {
                    final paused = session.paused();
                    final pending = session.pausedCount();
                    return TextButton(
                      onPressed: session.togglePause,
                      child: Text(
                        paused
                            ? 'Resume${pending > 0 ? ' (+$pending)' : ''}'
                            : 'Pause',
                      ),
                    );
                  }),
                  LWatch.value<bool>(
                    session.loading,
                    (isLoading) => TextButton(
                      onPressed: isLoading ? null : session.refresh,
                      child: const Text('Refresh'),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final payload = session.exportRedactedJson(
                          diagnostics.findings,
                          comparison: diagnostics.comparison);
                      await Clipboard.setData(ClipboardData(text: payload));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied redacted snapshot JSON.'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                    child: const Text('Copy JSON'),
                  ),
                  LWatch(() {
                    final count = diagnostics.findingsCount;
                    if (count == 0) return const SizedBox.shrink();
                    final hasErrors = diagnostics.hasErrorFindings;
                    return TextButton(
                      style: hasErrors
                          ? TextButton.styleFrom(foregroundColor: colors.error)
                          : null,
                      onPressed: () => navigation.selectTab(2),
                      child: Text('Findings ($count)'),
                    );
                  }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnattachedEmptyState extends StatelessWidget {
  const _UnattachedEmptyState();

  static const _snippet =
      '''import 'package:levit_devtools/levit_devtools.dart';

Future<void> main() async {
  await LevitDevTools.attach();
  runApp(const MyApp());
}''';

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();

    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'LevitDevTools is not attached in the running app',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Attach LevitDevTools in main() before runApp() to stream '
                    'redacted scopes, reactives, tasks, timeline events, and '
                    'diagnostics over the Dart VM Service.',
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const SelectableText(
                      _snippet,
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12),
                    ),
                  ),
                  LWatch.value<String?>(
                    session.errorMessage,
                    (error) => error == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              'Last error: $error',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      LWatch.value<bool>(
                        session.loading,
                        (loading) => FilledButton.icon(
                          onPressed: loading ? null : session.refresh,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(
                            loading ? 'Checking...' : 'Retry Connection',
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Clipboard.setData(
                            const ClipboardData(text: _snippet),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('Copy Snippet'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
