import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/explorer_controller.dart';
import '../controller/inspector_session_controller.dart';
import 'inspector_widgets.dart';

/// Scoped dialog controller owned by [showWatchDialog]'s [LScopedView].
class _WatchDialogController extends LevitController {
  _WatchDialogController(this._session, this.reactive)
      : _initialWatchList = _session.watchList;

  final InspectorSessionController _session;
  final LevitReactiveModel reactive;
  final LevitWatchList? _initialWatchList;

  static const operators = ['==', '!=', '<', '<=', '>', '>='];

  final operator = '=='.lx;
  final rawValue = ''.lx;
  final errorText = LxVar<String?>(null);

  bool submit() {
    try {
      if (!identical(_initialWatchList, _session.watchList)) {
        throw StateError('The target session changed.');
      }
      _session.armWatch(reactive.id, operator.value, rawValue.value);
      errorText.value = null;
      return true;
    } on FormatException catch (e) {
      errorText.value = e.message;
      return false;
    } on StateError catch (e) {
      errorText.value = e.message;
      return false;
    }
  }
}

Future<void> showWatchDialog(
  BuildContext context,
  LevitReactiveModel reactive,
) async {
  await showLevitDialog<void>(
    context: context,
    builder: (dialogContext) => LScopedView.put(
      () => _WatchDialogController(
        dialogContext.levit.find<InspectorSessionController>(),
        reactive,
      ),
      autoWatch: false,
      scopeName: 'watch_dialog',
      builder: (context, form) => AlertDialog(
        title: Text('Watch ${reactive.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LWatch.value<String>(
              form.operator,
              (op) => DropdownButton<String>(
                value: op,
                items: [
                  for (final choice in _WatchDialogController.operators)
                    DropdownMenuItem(value: choice, child: Text(choice)),
                ],
                onChanged: (next) {
                  if (next != null) form.operator.value = next;
                },
              ),
            ),
            LWatch.value<String?>(
              form.errorText,
              (error) => TextField(
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'JSON scalar',
                  hintText: '0.5, true, null, or "text"',
                  errorText: error,
                ),
                onChanged: (next) => form.rawValue.value = next,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.submit()) {
                Navigator.pop(dialogContext);
              }
            },
            child: const Text('Arm watch'),
          ),
        ],
      ),
    ),
  );
}

/// Retained conditional watch hits, including events preceding each match.
class WatchHistory extends StatelessWidget {
  const WatchHistory({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final explorer = context.levit.find<ExplorerController>();

    return LWatch(() {
      session.watchRevision();
      session.graphRevision();
      if (!session.attached()) {
        return const Center(child: Text('Inspector detached.'));
      }
      final watches = session.watchList?.watches ?? const [];
      if (!session.snapshot.supportsInspection) {
        return const Center(
          child: Padding(
            padding: panePadding,
            child: Text('Typed watches unavailable from this monitor.'),
          ),
        );
      }
      if (watches.isEmpty) {
        return const Center(
          child: Text('Select a scalar in the explorer and choose Add watch.'),
        );
      }
      return ListView(
        children: [
          for (final watch in watches)
            _watchTile(
              context,
              session,
              explorer,
              watch.toJson(includeHits: true),
            ),
        ],
      );
    });
  }

  Widget _watchTile(
    BuildContext context,
    InspectorSessionController session,
    ExplorerController explorer,
    Map<String, dynamic> rule,
  ) {
    final id = rule['reactiveId'] as int;
    final label = session.snapshot.variables[id]?.displayName ?? 'reactive:$id';
    final matches =
        rule['hitCount'] == 1 ? '1 hit' : "${rule['hitCount']} hits";
    return ExpansionTile(
      key: PageStorageKey((session.watchList?.sessionId, rule['watchId'])),
      title: Text('$label ${rule['operator']} ${jsonEncode(rule['value'])}'),
      subtitle: Text(
        "#$id · $matches · ${rule['droppedHits']} dropped · ${rule['ended'] == true ? 'Ended' : 'Active'}",
      ),
      trailing: IconButton(
        tooltip: "Remove watch ${rule['watchId']}",
        icon: const Icon(Icons.delete_outline),
        onPressed: () => session.removeWatch(rule['watchId'] as int),
      ),
      children: [
        if (session.snapshot.variables.containsKey(id))
          TextButton(
            onPressed: () {
              Scaffold.of(context).closeEndDrawer();
              explorer.openObject('reactive:$id');
            },
            child: Text('Inspect reactive #$id'),
          ),
        if (rule['hitCount'] == 0)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('No matching changes since this watch was armed.'),
          ),
        for (final hit in (rule['hits'] as List).reversed) _WatchHit(hit),
      ],
    );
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
          'Matched': jsonEncode(change['value']),
        }),
        if (preceding.isNotEmpty) const SectionTitle('Preceding events'),
        for (final event in preceding.whereType<Map>())
          Text(
            '#${event['seq']}  ${event['type']}  ${event['name'] ?? event['key'] ?? ''}',
            style: mono,
          ),
      ],
    );
  }
}
