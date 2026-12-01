// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import '../controller/inspector_session_controller.dart';
import '../controller/timeline_controller.dart';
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
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) => onChanged(v == '' ? null : v),
      );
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
      title: Row(
        children: [
          SizedBox(
            width: 85,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('#${event.seq}', style: mono),
                if (time.isNotEmpty)
                  Text(time, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: objectColor(
                      context,
                      event.category == 'di' ? 'scope' : 'var',
                    ),
                  ),
                ),
                Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
      children: [
        Align(alignment: Alignment.centerLeft, child: JsonPayload(d)),
      ],
    );
  }
}

class TimelineView extends StatelessWidget {
  const TimelineView({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final timeline = context.levit.find<TimelineController>();

    return Padding(
      padding: panePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('All events', style: Theme.of(context).textTheme.headlineSmall),
          Wrap(
            spacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: TextField(
                  controller: timeline.searchInput,
                  focusNode: timeline.searchFocus,
                  onChanged: (v) => timeline.search.value = v,
                  decoration: const InputDecoration(
                    labelText: 'Search events',
                    prefixIcon: Icon(Icons.search, size: 16),
                    isDense: true,
                  ),
                ),
              ),
              LBuilder<String?>(
                timeline.category,
                (category) => EventFilter(
                  value: category,
                  onChanged: (v) => timeline.category.value = v,
                ),
              ),
              TextButton(
                onPressed: timeline.clearLocalHistory,
                child: const Text('Clear local history'),
              ),
              LWatch(
                () => Text(
                  '${timeline.filteredTimeline.length} matching',
                  style: mono,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          Expanded(
            child: LWatch(() {
              final events = timeline.filteredTimeline;
              if (events.isEmpty) {
                return const Center(
                  child: Text('No matching retained events.'),
                );
              }
              return ListView.builder(
                itemCount: events.length,
                itemBuilder: (context, i) => EventRow(
                  events[i],
                  summary: session.summarizeEvent(events[i]),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}
