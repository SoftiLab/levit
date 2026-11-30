import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:levit_flutter/levit_flutter.dart';

import '../client/devtools_client.dart';
import '../controller/inspector_controller.dart';
import 'diagnostics_view.dart';
import 'inspection_view.dart';
import 'explorer_view.dart';
import 'task_tree_view.dart';
import 'timeline_view.dart';

/// Main Flutter DevTools screen for inspecting a live Levit application.
///
/// Owns a dedicated [LScope] hosting [LevitInspectorController]. When [client]
/// is omitted, resolves [LevitDevToolsClient] from the enclosing [LScope].
class LevitDevToolsScreen extends LScopedView<LevitInspectorController> {
  /// Optional explicit transport client; falls back to DI resolution.
  final LevitDevToolsClient? client;

  /// Whether [LevitInspectorController] should dispose the client when closed.
  final bool ownsClient;

  /// Creates the Levit DevTools inspector screen.
  const LevitDevToolsScreen({
    super.key,
    this.client,
    this.ownsClient = false,
  }) : super(autoWatch: false, scopeName: 'levit_devtools');

  @override
  void onConfigureScope(LevitScope scope) {
    final resolvedClient = client ?? scope.find<LevitDevToolsClient>();
    scope.put(
      () => LevitInspectorController(resolvedClient, ownsClient: ownsClient),
    );
  }

  @override
  Widget buildView(
    BuildContext context,
    LevitInspectorController controller,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = ColorScheme.fromSeed(
            seedColor: const Color(0xff499b77),
            brightness: dark ? Brightness.dark : Brightness.light)
        .copyWith(
      primary: dark ? const Color(0xff89e6bc) : const Color(0xff186546),
      surface: dark ? const Color(0xff121519) : const Color(0xfffafbfc),
      surfaceContainerLow:
          dark ? const Color(0xff191d21) : const Color(0xfff1f4f5),
    );
    return Theme(
        data: Theme.of(context).copyWith(
            colorScheme: palette,
            scaffoldBackgroundColor: palette.surface,
            dividerColor:
                dark ? const Color(0xff343b42) : const Color(0xffd5dce0),
            visualDensity: VisualDensity.compact),
        child: Scaffold(
            endDrawer: Drawer(
                width: 420,
                child: SafeArea(
                    child: Column(children: [
                  Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(children: [
                        const Expanded(
                            child: Text('Watches',
                                style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold))),
                        Builder(
                            builder: (context) => IconButton(
                                tooltip: 'Close watches',
                                onPressed: Scaffold.of(context).closeEndDrawer,
                                icon: const Icon(Icons.close)))
                      ])),
                  const Divider(height: 1),
                  const Expanded(child: WatchHistory())
                ]))),
            body: Builder(
                builder: (bodyContext) => Focus(
                    includeSemantics: false,
                    autofocus: true,
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent ||
                          event.logicalKey != LogicalKeyboardKey.slash ||
                          !controller.attached.value ||
                          Scaffold.of(bodyContext).isEndDrawerOpen) {
                        return KeyEventResult.ignored;
                      }
                      final focus = FocusManager.instance.primaryFocus?.context;
                      if (focus
                              ?.findAncestorWidgetOfExactType<EditableText>() !=
                          null) {
                        return KeyEventResult.ignored;
                      }
                      final timeline = controller.activeTabIndex.value == 3;
                      if (!timeline) {
                        controller.activeTabIndex.value = 0;
                        controller.detailOnMobile.value = false;
                      }
                      final target = timeline
                          ? controller.timelineFocus
                          : controller.explorerFocus;
                      target.requestFocus();
                      return KeyEventResult.handled;
                    },
                    child: Column(children: [
                      const _HeaderToolbar(),
                      const Divider(height: 1),
                      Expanded(
                          child: LWatch(() => !controller.attached()
                              ? const _UnattachedEmptyState()
                              : Column(children: [
                                  const _InspectorTabBar(),
                                  const Divider(height: 1),
                                  Expanded(
                                      child: LWatch(() =>
                                          switch (controller.activeTabIndex()) {
                                            1 => const TaskTreeView(),
                                            2 => const DiagnosticsView(),
                                            3 => const TimelineView(),
                                            _ => const ExplorerView()
                                          }))
                                ])))
                    ])))));
  }
}

class _InspectorTabBar extends LView<LevitInspectorController> {
  const _InspectorTabBar();
  static const tabs = ['State Explorer', 'Tasks', 'Diagnostics', 'Timeline'];

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final colors = Theme.of(context).colorScheme;
    final index = c.activeTabIndex();
    return ColoredBox(
        color: colors.surfaceContainerLow,
        child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var i = 0; i < tabs.length; i++)
                    Semantics(
                        selected: index == i,
                        button: true,
                        child: InkWell(
                            onTap: () {
                              c.explorerReturnTab.value = null;
                              c.activeTabIndex.value = i;
                            },
                            child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                decoration: BoxDecoration(
                                    border: Border(
                                        bottom: BorderSide(
                                            width: 2,
                                            color: index == i
                                                ? colors.primary
                                                : Colors.transparent))),
                                child: Text(tabs[i],
                                    style: TextStyle(
                                        color: index == i
                                            ? colors.primary
                                            : colors.onSurfaceVariant,
                                        fontWeight: FontWeight.w600)))))
                ]))));
  }
}

class _HeaderToolbar extends LView<LevitInspectorController> {
  const _HeaderToolbar();
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final connected = c.attached();
    final paused = c.paused();
    final pending = c.pausedCount();
    c.revision();
    final session = c.watchList?.sessionId;
    final count = c.watchList?.watches.length ?? 0;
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
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.hub_outlined, color: colors.primary, size: 20),
                const SizedBox(width: 8),
                const Text('Levit',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.7)),
                const SizedBox(width: 8),
                Text('DevTools',
                    style: TextStyle(color: colors.onSurfaceVariant)),
              ]),
              Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Tooltip(
                        message: session ?? 'No connected session',
                        child: Text(
                            connected
                                ? (paused ? 'Paused' : 'Connected (Read-Only)')
                                : 'Not Attached',
                            style: TextStyle(
                                color: connected
                                    ? colors.primary
                                    : colors.error))),
                    if (connected) ...[
                      OutlinedButton.icon(
                          onPressed: Scaffold.of(context).openEndDrawer,
                          icon: const Icon(Icons.visibility_outlined, size: 16),
                          label: Text(
                              count == 0 ? 'Watches' : 'Watches ($count)')),
                      TextButton(
                          onPressed: c.togglePause,
                          child: Text(paused
                              ? 'Resume${pending > 0 ? ' (+$pending)' : ''}'
                              : 'Pause')),
                      TextButton(
                          onPressed: c.loading() ? null : c.refresh,
                          child: const Text('Refresh')),
                      TextButton(
                          onPressed: () async {
                            await Clipboard.setData(
                                ClipboardData(text: c.exportRedactedJson()));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'Copied redacted snapshot JSON.'),
                                      duration: Duration(seconds: 2)));
                            }
                          },
                          child: const Text('Copy JSON')),
                      if (c.findings.isNotEmpty)
                        TextButton(
                            onPressed: () => c.activeTabIndex.value = 2,
                            child: Text('Findings (${c.findings.length})'))
                    ]
                  ])
            ]));
  }
}

class _UnattachedEmptyState extends LView<LevitInspectorController> {
  const _UnattachedEmptyState();

  static const _snippet =
      '''import 'package:levit_devtools/levit_devtools.dart';

Future<void> main() async {
  Levit.enableAutoLinking();
  await LevitDevTools.attach();
  runApp(const MyApp());
}''';

  @override
  Widget buildView(
    BuildContext context,
    LevitInspectorController controller,
  ) {
    final loading = controller.loading();
    final error = controller.errorMessage();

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
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Last error: $error',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: loading ? null : controller.refresh,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: Text(
                          loading ? 'Checking...' : 'Retry Connection',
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
