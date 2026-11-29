import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/inspector_controller.dart';
import 'inspector_widgets.dart';

Future<void> showWatchDialog(BuildContext context, LevitInspectorController c,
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
    if (!c.attached()) return const Center(child: Text('Inspector detached.'));
    final watches = c.watchList?.watches ?? [];
    if (!c.snapshot.supportsInspection) {
      return const Center(
          child: Padding(
              padding: panePadding,
              child: Text('Typed watches unavailable from this monitor.')));
    }
    if (watches.isEmpty) {
      return const Center(
          child: Text('Select a scalar in the explorer and choose Add watch.'));
    }
    return ListView(children: [
      for (final watch in watches)
        _watchTile(context, c, watch.toJson(includeHits: true)),
    ]);
  }

  Widget _watchTile(BuildContext context, LevitInspectorController c,
      Map<String, dynamic> rule) {
    final id = rule['reactiveId'] as int;
    final label = c.snapshot.variables[id]?.name ?? 'reactive:$id';
    final matches =
        rule['hitCount'] == 1 ? '1 hit' : "${rule['hitCount']} hits";
    return ExpansionTile(
        key: PageStorageKey((c.watchList?.sessionId, rule['watchId'])),
        title: Text('$label ${rule['operator']} ${jsonEncode(rule['value'])}'),
        subtitle: Text(
            "#$id · $matches · ${rule['droppedHits']} dropped · ${rule['ended'] == true ? 'Ended' : 'Active'}"),
        trailing: IconButton(
            tooltip: "Remove watch ${rule['watchId']}",
            icon: const Icon(Icons.delete_outline),
            onPressed: () => c.removeWatch(rule['watchId'] as int)),
        children: [
          if (c.snapshot.variables.containsKey(id))
            TextButton(
                onPressed: () {
                  Scaffold.of(context).closeEndDrawer();
                  c.openObject('reactive:$id');
                },
                child: Text('Inspect reactive #$id')),
          if (rule['hitCount'] == 0)
            const Padding(
                padding: EdgeInsets.all(12),
                child: Text('No matching changes since this watch was armed.')),
          for (final hit in (rule['hits'] as List).reversed) _WatchHit(hit)
        ]);
  }
}

class _WatchHit extends StatelessWidget {
  const _WatchHit(this.hit);
  final Map hit;

  @override
  Widget build(BuildContext context) {
    final change = hit['change'] as Map;
    final preceding = hit['context'] as List;
    return ExpansionTile(
      key: PageStorageKey((change['seq'], change['entryIndex'])),
      title: Text('Change #${change['seq']} · ${jsonEncode(change['value'])}'),
      subtitle: Text('${preceding.length} preceding events'),
      childrenPadding: panePadding,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FactList({
          'Time': change['timestamp'],
          'Previous': change['oldValue'],
          'Matched': jsonEncode(change['value'])
        }),
        if (preceding.isNotEmpty) const SectionTitle('Preceding events'),
        for (final event in preceding.whereType<Map>())
          Text(
              '#${event['seq']}  ${event['type']}  ${event['name'] ?? event['key'] ?? ''}',
              style: mono),
      ],
    );
  }
}
