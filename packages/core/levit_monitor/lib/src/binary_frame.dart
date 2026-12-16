part of '../levit_monitor_protocol.dart';

/// Internal, unstable SPI for negotiated WebSocket state updates.
///
/// Version 1 uses a version byte and record count, followed by up to 64
/// records of at most 256 bytes each. Each record starts with a big-endian
/// unsigned 32-bit sequence and a scalar tag, then an optional numeric payload
/// and eight length-prefixed ASCII strings. A length of 255 represents null.
/// Other event shapes travel in their original JSON text frames.
///
/// {@category SPI}
abstract final class LevitBinaryFrame {
  /// Wire revision advertised by the relay in its JSON acknowledgement.
  static const version = 1;

  /// Maximum events per acknowledged frame, independent of queue capacity.
  static const maxEvents = 64;
  static const _maxRecord = 256;
  static const _header = 2;

  // The scalar tag encodes null, false, true, int32, float64 or a string.
  // For strings the displayed new value is also the typed value.
  static const _null = 0,
      _false = 1,
      _true = 2,
      _int = 3,
      _double = 4,
      _text = 5;
  static const _fields = [
    'timestamp',
    'sessionId',
    'reactiveId',
    'name',
    'ownerId',
    'oldValue',
    'newValue',
    'valueType',
  ];

  /// Encodes the longest eligible prefix of [events] within [maxBytes].
  ///
  /// Returns null if the first event needs JSON, cannot fit or [maxCount]
  /// is less than one. Stops at a session boundary, a noncompact event or
  /// [maxCount] (capped at [maxEvents]). The last included sequence is the
  /// acknowledgement for the group. Never removes queue entries.
  static ({Uint8List bytes, int count, int lastSeq})? encode(
    Iterable<LevitEventEnvelope> events, {
    required int maxBytes,
    int maxCount = maxEvents,
  }) {
    if (maxBytes <= _header || maxCount < 1) return null;
    final recordLimit = min(maxEvents, maxCount);
    Uint8List? buffer;
    late ByteData data;
    late int lastSeq;
    var end = _header;
    var count = 0;
    String? session;
    records:
    for (final event in events) {
      final fields = event.data;
      // Only the private, fixed layout can be reconstructed losslessly.
      // Exclude redactions, stack traces and truncated previews.
      if (fields is! _StateChangeFields ||
          !identical(fields.keys, _StateChangeFields._typedKeys) ||
          fields['structuredValue'] is! _ScalarPreview ||
          event.seq < 0 ||
          event.seq > 0xffffffff ||
          event.sessionId.isEmpty ||
          (session != null && event.sessionId != session)) {
        break;
      }
      session = event.sessionId;
      if (buffer == null) {
        buffer = Uint8List(min(maxBytes, _header + recordLimit * _maxRecord));
        data = ByteData.sublistView(buffer);
      }
      final limit = min(buffer.length, end + _maxRecord);
      var pos = end;
      if (pos + 5 + _fields.length > limit) break;
      data.setUint32(pos, event.seq);
      pos += 4;
      final value = fields['typedValue'];
      // Dart compiled to JavaScript also classifies negative zero as an int.
      // Preserve its sign in the floating-point field.
      if (value is int && !identical(value, -0.0)) {
        if (value < -0x80000000 || value > 0x7fffffff) break;
        buffer[pos++] = _int;
        data.setInt32(pos, value);
        pos += 4;
      } else if (value is double) {
        buffer[pos++] = _double;
        data.setFloat64(pos, value);
        pos += 8;
      } else if (value is String) {
        if (fields['newValue'] != value) break;
        buffer[pos++] = _text;
      } else {
        buffer[pos++] = value == null
            ? _null
            : value == true
                ? _true
                : _false;
      }
      for (final key in _fields) {
        if (pos >= limit) break records;
        final text = fields[key] as String?;
        if (text == null) {
          buffer[pos++] = 255;
          continue;
        }
        if (pos + 1 + text.length > limit) break records;
        buffer[pos++] = text.length;
        for (var i = 0; i < text.length; i++) {
          final code = text.codeUnitAt(i);
          if (code > 127) break records;
          buffer[pos++] = code;
        }
      }
      end = pos;
      lastSeq = event.seq;
      if (++count == recordLimit) break;
    }
    if (count == 0) return null;
    buffer![0] = version;
    buffer[1] = count;
    return (
      bytes: Uint8List.sublistView(buffer, 0, end),
      count: count,
      lastSeq: lastSeq,
    );
  }

  /// Validates and decodes a complete frame before returning any envelopes.
  ///
  /// Throws [FormatException] synchronously on unknown revisions, invalid
  /// records, mixed or empty sessions, truncation or trailing bytes. Apply the
  /// transport's byte limit before calling this method.
  static List<LevitEventEnvelope> decode(Uint8List bytes) {
    const invalid = FormatException('Invalid Levit state frame.');
    if (bytes.length < _header ||
        bytes[0] != version ||
        bytes[1] == 0 ||
        bytes[1] > maxEvents ||
        bytes.length > _header + bytes[1] * _maxRecord) {
      throw invalid;
    }
    final data = ByteData.sublistView(bytes);
    var pos = _header;
    String? read() {
      if (pos >= bytes.length) throw invalid;
      final length = bytes[pos++];
      if (length == 255) return null;
      final start = pos;
      pos += length;
      if (pos > bytes.length) throw invalid;
      return ascii.decoder.convert(bytes, start, pos);
    }

    final events = <LevitEventEnvelope>[];
    for (var i = 0; i < bytes[1]; i++) {
      final start = pos;
      if (pos + 5 + _fields.length > bytes.length) throw invalid;
      final seq = data.getUint32(pos);
      pos += 4;
      final tag = bytes[pos++];
      Object? value;
      switch (tag) {
        case _null:
        case _text:
          break;
        case _false:
        case _true:
          value = tag == _true;
        case _int:
          value = data.getInt32(pos);
          pos += 4;
        case _double:
          final number = data.getFloat64(pos);
          if (!number.isFinite) throw invalid;
          value = number;
          pos += 8;
        default:
          throw invalid;
      }
      final timestamp = read() ?? (throw invalid);
      final session = read() ?? (throw invalid);
      if (session.isEmpty ||
          (events.isNotEmpty && events.first.sessionId != session)) {
        throw invalid;
      }
      final id = read() ?? (throw invalid);
      final name = read();
      final owner = read();
      final previous = read();
      final next = read();
      final type = read() ?? (throw invalid);
      if (tag == _text) value = next ?? (throw invalid);
      if (pos - start > _maxRecord) throw invalid;
      events.add(LevitEventEnvelope.stateChange(
        sessionId: session,
        seq: seq,
        timestamp: timestamp,
        reactiveId: id,
        name: name,
        ownerId: owner,
        isSensitive: false,
        oldValue: previous,
        newValue: next,
        valueType: type,
        typedValue: value,
      ));
    }
    if (pos != bytes.length) throw invalid;
    return events;
  }
}
