part of 'explorer_view.dart';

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
            'Preview type': item.previewType,
          }),
        ],
      );
}

class _ReactiveValue extends StatelessWidget {
  const _ReactiveValue(
    this.r, {
    required this.collectionKind,
    required this.details,
    required this.events,
  });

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
      _ => 0,
    };
    final worker = r.reactiveKind == 'worker';
    final stats = worker && value is Map ? value : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          worker
              ? 'Worker executions'
              : r.reactiveKind?.toLowerCase().contains('computed') == true
                  ? 'Computed result'
                  : 'Current value',
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 6),
        if (r.isSensitive)
          const Text('Sensitive value hidden')
        else if (worker && r.workerStatisticsEnabled == false)
          const Text('Worker statistics disabled')
        else if (stats != null) ...[
          Text(
            "${stats['runCount']} ${stats['runCount'] == 1 ? 'run' : 'runs'}",
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontSize: 22),
          ),
          FactList({
            'Last run': stats['lastRun'] ?? 'Never',
            'Last duration (µs)': stats['lastDurationUs'],
            'Total duration (µs)': stats['totalDurationUs'],
            'Execution': stats['isAsync'] == true ? 'Async' : 'Sync',
            'Status': stats['isProcessing'] == true ? 'Processing' : 'Idle',
            'Last error': stats['error'] ?? 'None',
          }),
        ] else if (collectionKind != null) ...[
          Text("$count ${count == 1 ? 'item' : 'items'} in preview"),
          Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              key: const PageStorageKey('collection-json'),
              title: const Text('Preview JSON'),
              children: [JsonPayload(value)],
            ),
          ),
        ] else if (value is List || value is Map)
          JsonPayload(value)
        else
          SelectableText(
            preview != null ? '$value' : r.value?.toString() ?? 'Unavailable',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontSize: 22),
          ),
        if (preview?['truncated'] == true) const Text('Truncated preview'),
        if (!details)
          const Text(
            'Reactive kind and structured values unavailable from this monitor.',
          ),
        if (!r.isSensitive && value is num) _ValueTrace(r.id, events),
        const SizedBox(height: 10),
        FactList({
          'Value type': r.valueType,
          'Assigned owner': r.ownerId ?? 'Unknown',
          'Cleanup registration': r.cleanupOwnerId ?? 'Unverified',
          'Active listeners': r.listenerCount,
        }),
      ],
    );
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(
          'Value history · ${points.length} writes · ${elapsed.inMilliseconds} ms',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        SizedBox(
          height: 42,
          width: double.infinity,
          child: CustomPaint(
            painter: _TracePainter(points, objectColor(context, 'var')),
          ),
        ),
      ],
    );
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
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      old.points != points || old.color != color;
}
