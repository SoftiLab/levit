import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/inspector_controller.dart';

/// Search and follow one-hop runtime relationships.
class DependencyBrowser extends LView<LevitInspectorController> {
  const DependencyBrowser({super.key});

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    c.revision();
    final anchor = c.dependencyAnchor();
    final snapshot = c.snapshot;
    final Map<String, dynamic> result;
    try {
      result = snapshot.inspectDependencies(
          anchor: anchor, query: c.dependencySearch(), limit: 500);
    } on StateError {
      return Center(
          child: TextButton(
        onPressed: () => c.navigateDependencies(null),
        child: const Text('Instance no longer present. Browse all nodes'),
      ));
    }
    final selected = result['anchor'] as Map?;
    final reactive = selected?['kind'] == 'reactive'
        ? snapshot.variables[selected?['reactiveId']]
        : null;
    return Column(children: [
      if (anchor != null)
        ListTile(
            leading: IconButton(
                tooltip: 'Browse all nodes',
                icon: const Icon(Icons.list),
                onPressed: () => c.navigateDependencies(null)),
            title: Text('${selected!['name']}'),
            subtitle: Text(anchor),
            trailing: reactive != null &&
                    !reactive.isSensitive &&
                    snapshot.supportsInspection
                ? TextButton(
                    onPressed: () => _watchDialog(context, c, reactive),
                    child: const Text('Add watch'))
                : null),
      TextField(
          controller: c.dependencyInput,
          decoration: const InputDecoration(
              labelText: 'Search dependencies', prefixIcon: Icon(Icons.search)),
          onChanged: (value) => c.dependencySearch.value = value),
      if (!snapshot.supportsInspection)
        const Text(
            'View subscriptions and typed watches unavailable from this producer.'),
      Expanded(
          child: ListView(children: [
        for (final n in result['nodes'] as List)
          ListTile(
              title: Text(n['name'] as String),
              subtitle: Text([
                if (n['relation'] != null) "${n['direction']} ${n['relation']}",
                n['id'],
              ].join(' · ')),
              onTap: () => c.navigateDependencies(n['id'] as String)),
        if (result['total'] == 0)
          const ListTile(title: Text('No matching relationships')),
        if (result['total'] > 500)
          const Text('Showing 500 results. Refine your search.'),
      ])),
    ]);
  }
}

Future<void> _watchDialog(BuildContext context, LevitInspectorController c,
    LevitReactiveModel reactive) async {
  var op = '==';
  var value = '';
  String? error;
  final session = c.watchList;
  await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
                  title: Text('Watch ${reactive.name}'),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButton<String>(
                        value: op,
                        items: [
                          for (final choice in [
                            '==',
                            '!=',
                            '<',
                            '<=',
                            '>',
                            '>='
                          ])
                            DropdownMenuItem(value: choice, child: Text(choice))
                        ],
                        onChanged: (next) => update(() => op = next!)),
                    TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                            labelText: 'JSON scalar',
                            hintText: '0.5, true, null, or "text"',
                            errorText: error),
                        onChanged: (next) => value = next),
                  ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () {
                          try {
                            if (!identical(session, c.watchList)) {
                              throw StateError('The target session changed.');
                            }
                            c.armWatch(reactive.id, op, value);
                            Navigator.pop(dialog);
                          } on FormatException catch (e) {
                            update(() => error = e.message);
                          } on StateError catch (e) {
                            update(() => error = e.message);
                          }
                        },
                        child: const Text('Arm watch')),
                  ])));
}

/// Retained conditional watch hits, including events preceding each match.
class WatchHistory extends LView<LevitInspectorController> {
  const WatchHistory({super.key});

  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    c.revision();
    final watches = c.watchList?.watches ?? [];
    if (watches.isEmpty) {
      return const Center(
          child: Text('Select a reactive in Dependencies to add a watch.'));
    }
    return ListView(children: [
      for (final watch in watches)
        _watchTile(c, watch.toJson(includeHits: true)),
    ]);
  }

  Widget _watchTile(LevitInspectorController c, Map<String, dynamic> rule) {
    final id = rule['reactiveId'] as int;
    final label = c.snapshot.variables[id]?.name ?? 'reactive:$id';
    final matches =
        rule['hitCount'] == 1 ? '1 hit' : "${rule['hitCount']} hits";
    return ExpansionTile(
        title: Text('$label ${rule['operator']} ${jsonEncode(rule['value'])}'),
        subtitle: Text(
            "$matches · ${rule['droppedHits']} dropped · ${rule['ended'] == true ? 'Ended' : 'Active'}"),
        trailing: IconButton(
            tooltip: "Remove watch ${rule['watchId']}",
            icon: const Icon(Icons.delete_outline),
            onPressed: () => c.removeWatch(rule['watchId'] as int)),
        children: [
          for (final hit in (rule['hits'] as List).reversed)
            ListTile(
                title: Text(
                    "Change #${hit['change']['seq']} · ${jsonEncode(hit['change']['value'])}"),
                subtitle: SelectableText(
                    const JsonEncoder.withIndent('  ').convert(hit)))
        ]);
  }
}
