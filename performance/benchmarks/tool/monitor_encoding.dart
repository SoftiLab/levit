import 'dart:convert';
import 'dart:io';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';

// Compare identical, already captured events. No transport I/O is timed.
class _Sink extends LevitTransport {
  @override
  void send(LevitMonitorEvent event) {}
}

const _count = 10000;
const _limit = 256 * 1024;

Future<List<LevitEventEnvelope>> _capture() async {
  final monitor = LevitMonitorMiddleware(
    transport: _Sink(),
    historyCapacity: _count,
    maxPendingEvents: _count + 1,
  )..enable();
  final count = 0.lx;
  try {
    for (var i = 1; i <= _count; i++) {
      count.value = i;
    }
    await monitor.flush();
    final events = monitor.history;
    if (events.length != _count || monitor.droppedEvents != 0) {
      throw StateError('Incomplete capture');
    }
    return events;
  } finally {
    monitor.disable();
    await count.dispose();
    await monitor.close();
  }
}

void _verify(List<LevitEventEnvelope> events) {
  final frame = LevitBinaryFrame.encode(events, maxBytes: _limit);
  if (frame == null || frame.count != events.length) {
    throw StateError('Unexpected JSON fallback');
  }
  final decoded = LevitBinaryFrame.decode(frame.bytes);
  for (var i = 0; i < events.length; i++) {
    final expected = jsonEncode(events[i].data);
    if (events[i].encode() != expected ||
        jsonEncode(decoded[i].data) != expected) {
      throw StateError('Wire mismatch at sequence ${events[i].seq}');
    }
  }
}

Future<void> main() async {
  final events = await _capture();
  final groups = <List<LevitEventEnvelope>>[];
  for (var i = 0; i < events.length; i += LevitBinaryFrame.maxEvents) {
    final group = events.skip(i).take(LevitBinaryFrame.maxEvents).toList();
    _verify(group);
    groups.add(group);
  }
  final direct = JsonUtf8Encoder(null, null, 512);
  final workloads = <String, int Function()>{
    'JSON then UTF-8': () => events.fold(
      0,
      (bytes, e) => bytes + utf8.encode(jsonEncode(e.data)).length,
    ),
    'Direct JSON UTF-8': () =>
        events.fold(0, (bytes, e) => bytes + direct.convert(e.data).length),
    'Envelope JSON then UTF-8': () =>
        events.fold(0, (bytes, e) => bytes + utf8.encode(e.encode()).length),
    'Grouped binary': () => groups.fold(
      0,
      (bytes, group) =>
          bytes +
          LevitBinaryFrame.encode(group, maxBytes: _limit)!.bytes.length,
    ),
  };
  final sizes = <String, int>{};
  final times = {for (final name in workloads.keys) name: <int>[]};
  final order = workloads.keys.toList();
  for (var round = 0; round < 16; round++) {
    for (var j = 0; j < order.length; j++) {
      final name = order[(round + j) % order.length];
      final encode = workloads[name]!;
      final timer = Stopwatch()..start();
      final bytes = encode();
      timer.stop();
      sizes[name] ??= bytes;
      if (bytes != sizes[name] || bytes == 0) throw StateError(name);
      if (round >= 4) times[name]!.add(timer.elapsedMicroseconds);
    }
  }
  stdout.writeln('Dart ${Platform.version}, $_count scalar changes');
  for (final name in order) {
    final sorted = times[name]!..sort();
    final median = (sorted[5] + sorted[6]) / 2000;
    final frames = name == 'Grouped binary' ? groups.length : events.length;
    stdout.writeln(
      '${name.padRight(26)} ${median.toStringAsFixed(2)} ms, '
      '${sizes[name]} bytes, $frames frames',
    );
  }
}
