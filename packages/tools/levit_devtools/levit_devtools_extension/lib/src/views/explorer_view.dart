import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/explorer_model.dart';
import '../controller/inspector_controller.dart';
import 'inspection_view.dart';
import 'inspector_widgets.dart';
import 'timeline_view.dart';

class ExplorerView extends LView<LevitInspectorController> {
  const ExplorerView({super.key});
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final n = c.selectedObject;
    return InspectorSplit(
        list: const _OwnershipTree(),
        detail: n == null
            ? Center(
                child: Text(c.selection() == null
                    ? 'No objects reported.'
                    : 'This object is no longer present.'))
            : _ObjectDetail(n, key: ValueKey('detail:${n.id}')),
        showDetail: c.detailOnMobile(),
        backLabel: 'State tree',
        back: () => c.detailOnMobile.value = false);
  }
}

class _OwnershipTree extends LView<LevitInspectorController> {
  const _OwnershipTree();
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final model = c.explorer;
    final rows = c.visibleObjects;
    final searching = c.explorerSearch().trim().isNotEmpty ||
        c.explorerFilter() != ExplorerFilter.all;
    final collapsed = c.collapsedBranches;
    final branches = model.children.keys.whereType<String>().toList();
    final allClosed = branches.isNotEmpty && branches.every(collapsed.contains);
    final selected = c.selectedObject?.id;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          child: Column(children: [
            Row(children: [
              const Expanded(
                  child: Text('State tree',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold))),
              TextButton(
                  onPressed: branches.isEmpty
                      ? null
                      : () => c.expandAllBranches(allClosed),
                  child: Text(allClosed ? 'Expand all' : 'Collapse all'))
            ]),
            TextField(
                controller: c.explorerInput,
                focusNode: c.explorerFocus,
                onChanged: (v) => c.explorerSearch.value = v,
                decoration: const InputDecoration(
                    labelText: 'Search objects',
                    hintText: 'Name, type, owner or #ID',
                    prefixIcon: Icon(Icons.search, size: 18),
                    border: OutlineInputBorder(),
                    isDense: true)),
            DropdownButton<ExplorerFilter>(
                isExpanded: true,
                value: c.explorerFilter(),
                items: [
                  for (final f in ExplorerFilter.values)
                    DropdownMenuItem(value: f, child: Text(f.label))
                ],
                onChanged: (v) {
                  if (v != null) c.explorerFilter.value = v;
                }),
          ])),
      const Divider(height: 1),
      Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('No matching objects.'))
              : ListView.builder(
                  itemCount: rows.length,
                  itemExtent: 34,
                  itemBuilder: (context, index) {
                    final (node, depth) = rows[index];
                    final expandable = model.children.containsKey(node.id);
                    final open = searching || !collapsed.contains(node.id);
                    return Container(
                        key: ValueKey('row:${node.id}'),
                        color: node.id == selected
                            ? Theme.of(context)
                                .colorScheme
                                .primary
                                .withAlpha(22)
                            : null,
                        padding: EdgeInsets.only(
                            left: 6 + math.min(depth, 6) * 12.0, right: 5),
                        child: Row(children: [
                          SizedBox(
                              width: 24,
                              child: expandable
                                  ? IconButton(
                                      padding: EdgeInsets.zero,
                                      tooltip:
                                          '${open ? 'Collapse' : 'Expand'} ${node.name}',
                                      icon: Icon(
                                          open
                                              ? Icons.expand_more
                                              : Icons.chevron_right,
                                          size: 16),
                                      onPressed: () {
                                        if (searching) {
                                          c.filterObjects(ExplorerFilter.all);
                                          for (final p in model.path(node)) {
                                            c.expandBranch(p.id, true);
                                          }
                                        }
                                        c.expandBranch(node.id, !open);
                                      })
                                  : null),
                          Expanded(
                              child: Semantics(
                                  key: ValueKey(node.id),
                                  container: true,
                                  onTap: () =>
                                      c.openObject(node.id, reveal: false),
                                  button: true,
                                  selected: selected == node.id,
                                  label:
                                      'Inspect ${node.name}, ${node.family}, ${node.id}',
                                  excludeSemantics: true,
                                  child: InkWell(
                                      onTap: () =>
                                          c.openObject(node.id, reveal: false),
                                      child: Row(children: [
                                        KindBadge(node.family),
                                        const SizedBox(width: 7),
                                        Expanded(
                                            child: Text(node.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 13))),
                                        if (expandable)
                                          Text(
                                              '${model.children[node.id]!.length}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall)
                                      ]))))
                        ]));
                  })),
      const Divider(height: 1),
      const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(spacing: 12, runSpacing: 6, children: [
            _LegendItem('scope', 'Scope'),
            _LegendItem('controller', 'Controller'),
            _LegendItem('store', 'Store'),
            _LegendItem('var', 'Reactive')
          ])),
    ]);
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem(this.kind, this.label);
  final String kind, label;
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        KindBadge(kind),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall)
      ]);
}

class _ObjectDetail extends LView<LevitInspectorController> {
  const _ObjectDetail(this.node, {super.key});
  final ExplorerObject node;

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    c.revision();
    final n = node,
        r = n.reactive,
        scope = n.scope,
        registration = n.registration;
    final owned = c.explorer.children[n.id] ?? const <ExplorerObject>[];
    final path = c.explorer.path(n);
    final meta = n.metadata;
    final current = r?.structuredValue;
    final canWatch = r != null &&
        !r.isSensitive &&
        c.snapshot.supportsInspection &&
        (current == null
            ? !c.snapshot.supportsReactiveDetails
            : isLevitScalar(current['value']));
    final events = c.snapshot.events;
    final includeChildren = c.includeChildren();
    final item = n.item;
    final ids = item == null
        ? c.explorer.familyOf(n, includeChildren && n.collectionKind == null)
        : {item.sourceId};
    final filter = c.relatedFilter(), query = c.relatedSearch().trim();
    final related = events.reversed
        .where((e) =>
            ExplorerModel.related(e, ids, includeChildren: includeChildren) &&
            c.matchesEvent(e, filter, query))
        .toList();
    return ListView(key: PageStorageKey(n.id), padding: panePadding, children: [
      if (c.explorerReturnTab() case final tab?)
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                onPressed: () {
                  c.activeTabIndex.value = tab;
                  c.explorerReturnTab.value = null;
                },
                icon: const Icon(Icons.arrow_back, size: 16),
                label:
                    Text(tab == 1 ? 'Back to Tasks' : 'Back to Diagnostics'))),
      if (path.length > 1)
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final parent in path.take(path.length - 1)) ...[
            TextButton(
                onPressed: () => c.openObject(parent.id),
                child: Text(parent.name)),
            const Text('/')
          ],
          Text(n.name)
        ]),
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 16,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              KindBadge(n.family),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(
                      item == null
                          ? '${n.kind}  /  ${n.id}'
                          : 'Collection item',
                      style: mono))
            ]),
            if (canWatch)
              OutlinedButton.icon(
                  onPressed: () => showWatchDialog(context, c, r),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add watch')),
          ]),
      Semantics(
          header: true,
          container: true,
          child: Text(n.name,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontSize: 24, fontWeight: FontWeight.w700))),
      const SizedBox(height: 12),
      Panel(item != null
          ? _CollectionItemDetail(item)
          : r == null
              ? FactList({
                  if (n.kind == 'view') 'Mount state': 'Mounted',
                  if (scope != null) ...{
                    'Lifecycle': scope.progress['isClosing'] == true
                        ? 'Closing'
                        : 'Active',
                    'Pending initializations':
                        scope.progress['pendingInitializations'] ??
                            'Unavailable',
                    'Registrations': owned
                        .where(
                            (o) => o.registration != null || o.metadata != null)
                        .length
                  },
                  if (registration != null || meta != null) ...{
                    'Registration': registration?.status.name ??
                        (meta?['isInstantiated'] == true
                            ? 'active'
                            : 'registered'),
                    'Flags': [
                      if (registration?.isLazy == true) 'lazy',
                      if (registration?.isAsync == true) 'async',
                      if (registration?.isFactory == true ||
                          meta?['isFactory'] == true)
                        'factory',
                      if (meta?['permanent'] == true) 'permanent',
                      if (registration?.isFactory != true &&
                          meta?['isFactory'] != true)
                        'singleton'
                    ].join(' · '),
                    if (meta?['aliasOf'] != null) 'Alias of': meta?['aliasOf'],
                  }
                })
              : _ReactiveValue(r,
                  collectionKind: n.collectionKind,
                  details: c.snapshot.supportsReactiveDetails,
                  events: events)),
      if (r != null && !c.snapshot.supportsInspection)
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
                'View subscriptions and typed watches unavailable from this monitor.')),
      if (c.explorer.progressDetails[n.id] case final entries?)
        ExpansionTile(
            title: const Text('Tagged registration metadata'),
            childrenPadding: panePadding,
            children: [
              const Text(
                  'The scope reports opaque tags separately from live registration IDs.'),
              JsonPayload(entries)
            ]),
      if (item == null) _Relationships(n),
      if (r != null &&
          (c.watchList?.watches.any((w) => w.reactiveId == r.id) ?? false))
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                onPressed: Scaffold.of(context).openEndDrawer,
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Watch history'))),
      SectionTitle(item == null ? 'Related events' : 'Collection events'),
      Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (owned.isNotEmpty && item == null && n.collectionKind == null)
              FilterChip(
                  label: const Text('Include children'),
                  selected: c.includeChildren(),
                  onSelected: (v) => c.includeChildren.value = v),
            EventFilter(
                value: c.relatedFilter(),
                onChanged: (v) => c.relatedFilter.value = v),
            SizedBox(
                width: 180,
                child: TextField(
                    controller: c.relatedInput,
                    onChanged: (v) => c.relatedSearch.value = v,
                    decoration: const InputDecoration(
                        labelText: 'Search related events', isDense: true))),
          ]),
      if (related.isEmpty)
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('No matching retained events.')),
      for (final e in related) EventRow(e, summary: c.summarizeEvent(e)),
    ]);
  }
}

class _Relationships extends LView<LevitInspectorController> {
  const _Relationships(this.node);
  final ExplorerObject node;
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final model = c.explorer;
    final links = <String, Set<String>>{};
    void add(String label, String? id) {
      if (id != null && model.objects.containsKey(id)) {
        (links[label] ??= {}).add(id);
      }
    }

    add('Alias of', model.aliasTarget(node));
    if ((node.reactive != null || node.kind == 'view') &&
        model.objects.containsKey(node.id)) {
      final result = c.snapshot.inspectDependencies(
          anchor: node.id, limit: model.objects.length * 3 + 1);
      for (final link in (result['nodes'] as List).whereType<Map>()) {
        final outgoing = link['direction'] == 'outgoing';
        final id = link['id'] as String;
        final relation = switch (link['relation']) {
          'reads' => outgoing ? 'Reads' : 'Read by',
          'observes' => outgoing
              ? (node.family == 'worker' ? 'Triggered by' : 'Observes')
              : (model.objects[id]?.family == 'worker'
                  ? 'Triggers'
                  : 'Observed by'),
          _ => null
        };
        if (relation != null) add(relation, id);
      }
    }
    if (links.isEmpty) return const SizedBox.shrink();
    final query = c.relationSearch().trim().toLowerCase();
    final matches = [
      for (final entry in links.entries)
        for (final id in entry.value)
          if ('${entry.key} ${model.objects[id]!.name} $id'
              .toLowerCase()
              .contains(query))
            (entry.key, model.objects[id]!)
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionTitle('Relationships'),
      TextField(
          controller: c.relationInput,
          onChanged: (v) => c.relationSearch.value = v,
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 16),
              labelText: 'Search relationships',
              isDense: true)),
      if (matches.isEmpty)
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('No matching relationships.')),
      for (final label in links.keys)
        if (matches.any((m) => m.$1 == label))
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 90,
                    child: Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(label,
                            style: Theme.of(context).textTheme.labelMedium))),
                Expanded(
                    child: Wrap(spacing: 4, children: [
                  for (final (_, target) in matches.where((m) => m.$1 == label))
                    Semantics(
                        key: ValueKey('$label ${target.id}'),
                        onTap: () => c.openObject(target.id),
                        button: true,
                        label: '$label ${target.name}, ${target.id}',
                        excludeSemantics: true,
                        child: TextButton(
                            onPressed: () => c.openObject(target.id),
                            child: Text(target.name)))
                ]))
              ])),
    ]);
  }
}

class _CollectionItemDetail extends StatelessWidget {
  const _CollectionItemDetail(this.item);
  final CollectionItem item;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Current value', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 6),
          JsonPayload(item.value),
          const SizedBox(height: 10),
          FactList({
            'Collection': item.parentKind,
            'Preview type': item.previewType
          }),
        ],
      );
}

class _ReactiveValue extends StatelessWidget {
  const _ReactiveValue(this.r,
      {required this.collectionKind,
      required this.details,
      required this.events});
  final LevitReactiveModel r;
  final String? collectionKind;
  final bool details;
  final List<LevitEventEnvelope> events;
  @override
  Widget build(BuildContext context) {
    final preview = r.structuredValue;
    final value = preview?['value'];
    final count = switch (value) {
      List() => value.length,
      Map() => value.length,
      _ => 0
    };
    final worker = r.reactiveKind == 'worker';
    final stats = worker && value is Map ? value : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
          worker
              ? 'Worker executions'
              : r.reactiveKind?.toLowerCase().contains('computed') == true
                  ? 'Computed result'
                  : 'Current value',
          style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 6),
      if (r.isSensitive)
        const Text('Sensitive value hidden')
      else if (worker && r.workerStatisticsEnabled == false)
        const Text('Worker statistics disabled')
      else if (stats != null) ...[
        Text("${stats['runCount']} ${stats['runCount'] == 1 ? 'run' : 'runs'}",
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontSize: 22)),
        FactList({
          'Last run': stats['lastRun'] ?? 'Never',
          'Last duration (µs)': stats['lastDurationUs'],
          'Total duration (µs)': stats['totalDurationUs'],
          'Execution': stats['isAsync'] == true ? 'Async' : 'Sync',
          'Status': stats['isProcessing'] == true ? 'Processing' : 'Idle',
          'Last error': stats['error'] ?? 'None'
        })
      ] else if (collectionKind != null) ...[
        Text("$count ${count == 1 ? 'item' : 'items'} in preview"),
        Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
                key: const PageStorageKey('collection-json'),
                title: const Text('Preview JSON'),
                children: [JsonPayload(value)])),
      ] else if (value is List || value is Map)
        JsonPayload(value)
      else
        SelectableText(
            preview != null ? '$value' : r.value?.toString() ?? 'Unavailable',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontSize: 22)),
      if (preview?['truncated'] == true) const Text('Truncated preview'),
      if (!details)
        const Text(
            'Reactive kind and structured values unavailable from this monitor.'),
      if (!r.isSensitive && value is num) _ValueTrace(r.id, events),
      const SizedBox(height: 10),
      FactList(
          {'Value type': r.valueType, 'Active listeners': r.listenerCount}),
    ]);
  }
}

class _ValueTrace extends StatelessWidget {
  const _ValueTrace(this.id, this.events);
  final int id;
  final List<LevitEventEnvelope> events;
  @override
  Widget build(BuildContext context) {
    final points = <(int, double)>[];
    final writes = <int>{};
    for (final event in events) {
      final data = event.data;
      final entries = switch (event.type) {
        'state_change' => [data],
        'batch' => (data['entries'] as List? ?? const []).whereType<Map>(),
        _ => const <Map>[],
      };
      for (final entry in entries) {
        final value = entry['typedValue'];
        if (entry['reactiveId'].toString() != '$id' ||
            value is! num ||
            !value.isFinite) {
          continue;
        }
        final seq = entry['writeSeq'] as int? ??
            (event.type == 'state_change' ? event.seq : null);
        if (seq != null && !writes.add(seq)) continue;
        final time =
            DateTime.tryParse('${data['timestamp']}')?.microsecondsSinceEpoch;
        if (time != null) points.add((time, value.toDouble()));
      }
    }
    if (points.length < 2) return const SizedBox.shrink();
    final elapsed = Duration(microseconds: points.last.$1 - points.first.$1);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Text(
          'Value history · ${points.length} writes · ${elapsed.inMilliseconds} ms',
          style: Theme.of(context).textTheme.labelSmall),
      SizedBox(
          height: 42,
          width: double.infinity,
          child: CustomPaint(
              painter: _TracePainter(points, objectColor(context, 'var'))))
    ]);
  }
}

class _TracePainter extends CustomPainter {
  const _TracePainter(this.points, this.color);
  final List<(int, double)> points;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final values = points.map((p) => p.$2);
    final min = values.reduce(math.min), max = values.reduce(math.max);
    final duration = points.last.$1 - points.first.$1;
    double y(double v) => max == min
        ? size.height / 2
        : 3 + (size.height - 6) * (1 - (v - min) / (max - min));
    final path = Path()..moveTo(0, y(points.first.$2));
    for (var i = 1; i < points.length; i++) {
      final fraction = duration > 0
          ? ((points[i].$1 - points.first.$1) / duration).clamp(0, 1)
          : i / (points.length - 1);
      final x = size.width * fraction;
      path
        ..lineTo(x, y(points[i - 1].$2))
        ..lineTo(x, y(points[i].$2));
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.points != points || old.color != color;
}
