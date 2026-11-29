import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/inspector_controller.dart';
import 'inspector_widgets.dart';

class EventFilter extends StatelessWidget {
  const EventFilter({super.key, required this.value, required this.onChanged});
  final String? value;
  final ValueChanged<String?> onChanged;
  static const choices = {
    '': 'All events',
    'log': 'Logs',
    'diagnostics': 'Diagnostic evidence',
    'updates': 'Value changes',
    'workers': 'Worker runs',
    'tasks': 'Task transitions',
    'subscriptions': 'Subscriptions',
    'creation': 'Creation',
    'state': 'Category · State',
    'di': 'Category · DI',
    'custom': 'Category · Custom',
    'error': 'Category · Error',
  };
  @override
  Widget build(BuildContext context) => DropdownButton<String>(
      value: value ?? '',
      items: [
        for (final e in choices.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value))
      ],
      onChanged: (v) => onChanged(v == '' ? null : v));
}

/// Compact disclosure used for both the full timeline and object-specific history.
class EventRow extends StatelessWidget {
  const EventRow(this.event, {super.key, required this.summary});
  final LevitEventEnvelope event;
  final String summary;
  @override
  Widget build(BuildContext context) {
    final d = event.data;
    final stamp = DateTime.tryParse('${d['timestamp']}')?.toLocal();
    final time = stamp?.toIso8601String().substring(11, 23) ?? '';
    final label =
        event.type == 'log' ? 'Log · ${d['level'] ?? ''}' : event.type;
    return ExpansionTile(
        key: PageStorageKey((event.sessionId, event.seq)),
        dense: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        childrenPadding: const EdgeInsets.all(12),
        title: Row(children: [
          SizedBox(
              width: 85,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('#${event.seq}', style: mono),
                    if (time.isNotEmpty)
                      Text(time, style: Theme.of(context).textTheme.labelSmall)
                  ])),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(label,
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: objectColor(context,
                            event.category == 'di' ? 'scope' : 'var'))),
                Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis)
              ]))
        ]),
        children: [
          Align(alignment: Alignment.centerLeft, child: JsonPayload(d))
        ]);
  }
}

class TimelineView extends LView<LevitInspectorController> {
  const TimelineView({super.key});
  @override
  Widget buildView(BuildContext context, LevitInspectorController c) {
    final events = c.filteredTimeline;
    return Padding(
        padding: panePadding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('All events', style: Theme.of(context).textTheme.headlineSmall),
          Wrap(
              spacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                    width: 220,
                    child: TextField(
                        controller: c.timelineSearchController,
                        focusNode: c.timelineFocus,
                        onChanged: (v) => c.timelineSearch.value = v,
                        decoration: const InputDecoration(
                            labelText: 'Search events',
                            prefixIcon: Icon(Icons.search, size: 16),
                            isDense: true))),
                EventFilter(
                    value: c.timelineCategory(),
                    onChanged: (v) => c.timelineCategory.value = v),
                TextButton(
                    onPressed: c.clearLocalTimeline,
                    child: const Text('Clear local history')),
                Text('${events.length} matching', style: mono)
              ]),
          const SizedBox(height: 12),
          const Divider(height: 1),
          Expanded(
              child: events.isEmpty
                  ? const Center(child: Text('No matching retained events.'))
                  : ListView.builder(
                      itemCount: events.length,
                      itemBuilder: (context, i) => EventRow(events[i],
                          summary: c.summarizeEvent(events[i]))))
        ]));
  }
}
