import 'dart:math' as math;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/explorer_controller.dart';
import '../controller/explorer_model.dart';
import '../controller/inspector_navigation_controller.dart';
import '../controller/inspector_preferences.dart';
import '../controller/inspector_session_controller.dart';
import 'inspection_view.dart';
import 'inspector_widgets.dart';
import 'timeline_view.dart';

part 'explorer_detail.dart';
part 'explorer_value.dart';

class ExplorerView extends StatelessWidget {
  const ExplorerView({super.key});

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    return LWatch.value<bool>(
      explorer.detailOnMobile,
      (showDetail) => InspectorSplit(
        list: const _OwnershipTree(),
        detail: const _SelectedObjectDetailPane(),
        showDetail: showDetail,
        backLabel: 'State tree',
        back: explorer.closeMobileDetail,
      ),
    );
  }
}

class _SelectedObjectDetailPane extends StatelessWidget {
  const _SelectedObjectDetailPane();

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    return LWatch(() {
      final node = explorer.selectedObject;
      if (node == null) {
        return Center(
          child: Text(
            explorer.selection() == null
                ? 'No objects reported.'
                : 'This object is no longer present.',
          ),
        );
      }
      return _ObjectDetail(node, key: ValueKey('detail:${node.id}'));
    });
  }
}

class _OwnershipTree extends StatelessWidget {
  const _OwnershipTree();

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    final session = context.levit.find<InspectorSessionController>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'State tree',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  LWatch(() {
                    final hasBranches = session.explorer.children.keys
                        .whereType<String>()
                        .isNotEmpty;
                    final allClosed = explorer.allBranchesCollapsed;
                    return TextButton(
                      onPressed: !hasBranches
                          ? null
                          : () => explorer.expandAllBranches(allClosed),
                      child: Text(allClosed ? 'Expand all' : 'Collapse all'),
                    );
                  }),
                ],
              ),
              ClearableSearchField(
                controller: explorer.searchInput,
                query: explorer.search,
                focusNode: explorer.searchFocus,
                onChanged: (v) => explorer.search.value = v,
                onClear: explorer.clearSearch,
                labelText: 'Search objects',
                hintText: 'Name, type, owner or #ID',
                prefixIcon: Icons.search,
                outlined: true,
              ),
              LWatch.value<ExplorerFilter>(
                explorer.filter,
                (activeFilter) => DropdownButton<ExplorerFilter>(
                  isExpanded: true,
                  value: activeFilter,
                  items: [
                    for (final f in ExplorerFilter.values)
                      DropdownMenuItem(value: f, child: Text(f.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) explorer.filter.value = v;
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LWatch(() {
            final model = session.explorer;
            final rows = explorer.visibleObjects;
            if (rows.isEmpty) {
              return const Center(child: Text('No matching objects.'));
            }
            final searching = explorer.isSearching;
            final collapsed = explorer.collapsedBranches;
            return ListView.builder(
              itemCount: rows.length,
              itemExtent: 34,
              itemBuilder: (context, index) {
                final (node, depth) = rows[index];
                final expandable = model.children.containsKey(node.id);
                final open = searching || !collapsed.contains(node.id);
                final childCount =
                    expandable ? model.children[node.id]!.length : 0;
                return _TreeRow(
                  key: ValueKey('row:${node.id}'),
                  node: node,
                  depth: depth,
                  expandable: expandable,
                  open: open,
                  childCount: childCount,
                );
              },
            );
          }),
        ),
        const Divider(height: 1),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _LegendItem('scope', 'Scope'),
              _LegendItem('controller', 'Controller'),
              _LegendItem('store', 'Store'),
              _LegendItem('var', 'Reactive'),
            ],
          ),
        ),
      ],
    );
  }
}

class _TreeRow extends StatelessWidget {
  const _TreeRow({
    super.key,
    required this.node,
    required this.depth,
    required this.expandable,
    required this.open,
    required this.childCount,
  });

  final ExplorerObject node;
  final int depth;
  final bool expandable;
  final bool open;
  final int childCount;

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    return LWatch(() {
      final isSelected = explorer.selectedObject?.id == node.id;
      return Container(
        color: isSelected
            ? Theme.of(context).colorScheme.primary.withAlpha(22)
            : null,
        padding: EdgeInsets.only(left: 6 + math.min(depth, 6) * 12.0, right: 5),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: expandable
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '${open ? 'Collapse' : 'Expand'} ${node.name}',
                      icon: Icon(
                        open ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                      ),
                      onPressed: () => explorer.toggleBranch(node, open),
                    )
                  : null,
            ),
            Expanded(
              child: Semantics(
                key: ValueKey(node.id),
                container: true,
                onTap: () => explorer.openObject(node.id, reveal: false),
                button: true,
                selected: isSelected,
                label: 'Inspect ${node.name}, ${node.family}, ${node.id}',
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => explorer.openObject(node.id, reveal: false),
                  child: Row(
                    children: [
                      KindBadge(node.family),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      if (explorer.inlinePreviewOf(node) case final preview?)
                        Flexible(
                          flex: 0,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 112),
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: mono.copyWith(
                                  fontSize: 11,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (expandable)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            '$childCount',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem(this.kind, this.label);
  final String kind, label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KindBadge(kind),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      );
}
