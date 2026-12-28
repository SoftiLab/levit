import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../levit_monitor.dart';

/// An IO-only transport that appends frozen [LevitMonitorEvent]s to a file as
/// newline-delimited JSON (NDJSON).
///
/// Available from `package:levit_monitor/levit_monitor_io.dart` (not supported
/// in browser builds). Asynchronous `IOSink` errors are recorded immediately
/// and surfaced as [LevitMonitorException] on [flush] or [close]. Calling
/// [send] after [close] starts throws a [StateError].
///
/// For security, avoid placing logs in shared world-writable directories;
/// symlink target paths are rejected on construction, and [maxBytes] caps the
/// file at 50 MiB unless you choose another limit.
///
/// ```dart
/// import 'package:levit_monitor/levit_monitor_io.dart';
///
/// await LevitMonitor.attach(
///   transport: LevitFileTransport('logs/levit_events.ndjson'),
/// );
/// ```
///
/// {@category Middleware & Monitoring}
class LevitFileTransport extends LevitTransport {
  final File _file;

  /// Default for [maxBytes]: 50 MiB.
  static const int defaultMaxBytes = 50 * 1024 * 1024;

  /// Maximum cumulative file size in UTF-8 bytes, or `null` for no limit.
  ///
  /// Initialized from the existing file length when the transport opens.
  /// Events whose serialized line would exceed this cap are dropped and
  /// counted in [droppedEvents], while smaller subsequent events that fit
  /// within the remaining budget are still appended.
  final int? maxBytes;
  late final IOSink _sink;
  late final Future<void> _sinkDone;
  Future<void>? _closing;
  int _writtenBytes = 0;
  int _dropped = 0;
  final List<AsyncError> _failures = [];

  /// Creates a [LevitFileTransport] opening [filePath] in [FileMode.append].
  ///
  /// Throws a [RangeError] if [maxBytes] is `< 1`, or a
  /// [FileSystemException] if [filePath] is a symbolic link at construction
  /// time. [maxBytes] defaults to [defaultMaxBytes]; pass `null` only when
  /// something else limits or rotates the file. The cumulative file size (existing
  /// bytes on disk plus newly appended UTF-8 bytes) is capped at [maxBytes];
  /// events that would exceed the remaining budget are dropped and counted in
  /// [droppedEvents] while smaller subsequent events that fit are still
  /// appended.
  LevitFileTransport(String filePath, {this.maxBytes = defaultMaxBytes})
      : _file = File(filePath) {
    if (maxBytes != null && maxBytes! < 1) {
      throw RangeError.value(maxBytes!, 'maxBytes', 'Must be at least 1.');
    }
    if (FileSystemEntity.isLinkSync(filePath)) {
      throw FileSystemException(
        'Refusing to open symbolic link as log target.',
        filePath,
      );
    }
    if (_file.existsSync()) {
      _writtenBytes = _file.lengthSync();
    }
    _sink = _file.openWrite(mode: FileMode.append);
    // Observe asynchronous IO failures immediately, even before flush/close.
    _sinkDone = _sink.done.then<void>((_) {}, onError: _recordFailure);
  }

  void _recordFailure(Object error, StackTrace stack) {
    if (_failures.length < 32) _failures.add(AsyncError(error, stack));
  }

  @override
  int get droppedEvents => _dropped;

  @override
  Stream<void> get onConnect => const Stream<void>.empty();

  @override
  void send(LevitMonitorEvent event) {
    if (_closing != null) throw StateError('File transport is closing.');
    final line = utf8.encode('${event.freeze().encode()}\n');
    final limit = maxBytes;
    if (limit != null) {
      final bytes = line.length;
      if (_writtenBytes + bytes > limit) {
        _dropped++;
        return;
      }
      _writtenBytes += bytes;
    }
    _sink.add(line);
  }

  @override
  Future<void> flush() async {
    try {
      await _sink.flush();
    } catch (error, stack) {
      _recordFailure(error, stack);
    }
    if (_failures.isNotEmpty) {
      throw LevitMonitorException(_failures);
    }
  }

  /// Flushes pending writes and closes the underlying file sink.
  ///
  /// Idempotent: subsequent calls return the same completion [Future]. Throws
  /// [LevitMonitorException] if any write, flush, or close IO errors occurred.
  @override
  Future<void> close() => _closing ??= () async {
        final errors = <AsyncError>[];
        try {
          await flush();
        } on LevitMonitorException catch (error) {
          errors.addAll(error.failures);
        }
        try {
          await _sink.close();
        } catch (error, stack) {
          _recordFailure(error, stack);
        }
        await _sinkDone;
        if (_failures.isNotEmpty) {
          errors.addAll(_failures);
        }
        if (errors.isNotEmpty) throw LevitMonitorException(errors);
      }();
}
