/// Platform-independent, immutable wire format for the local Levit inspector.
library;

import 'dart:convert';
import 'dart:collection';

/// A JSON-only envelope. No live reactive, dependency or application object is
/// retained. Redaction must happen before construction, at the producer boundary.
///
/// Rejects cyclic structures ([JsonCyclicError]) and non-finite numbers or
/// non-JSON values (`JsonUnsupportedObjectError`).
///
/// {@category Middleware & Monitoring}
final class LevitEventEnvelope {
  /// Deeply frozen JSON payload map backing this envelope.
  final Map<String, dynamic> data;
  LevitEventEnvelope._(this.data);

  /// Shared UTF-16 code unit budget for strings in one structured preview.
  static const maxPreviewStringLength = 1024;

  /// Captures a scalar state update using a shared immutable field layout.
  /// Display values are already redacted. A non-sensitive JSON scalar in
  /// [typedValue] preserves its original type for inspector comparisons.
  factory LevitEventEnvelope.stateChange({
    required String sessionId,
    required int seq,
    required String timestamp,
    required String reactiveId,
    required String? name,
    required String? ownerId,
    required bool isSensitive,
    required String? oldValue,
    required String? newValue,
    required String valueType,
    Object? typedValue = _absent,
    String? stackTrace,
  }) {
    final hasScalar = !isSensitive && isLevitScalar(typedValue);
    return LevitEventEnvelope._(
      _StateChangeFields([
        seq,
        timestamp,
        sessionId,
        reactiveId,
        name,
        ownerId,
        isSensitive,
        'state_change',
        oldValue,
        newValue,
        valueType,
        false,
        'state',
        if (hasScalar) typedValue,
        if (hasScalar)
          typedValue is String && typedValue.length > maxPreviewStringLength
              ? Map<String, Object?>.unmodifiable({
                  'value':
                      '${_truncateUtf16(typedValue, maxPreviewStringLength)}<truncated>',
                  'truncated': true
                })
              : _ScalarPreview(typedValue),
        if (stackTrace != null) stackTrace,
      ], hasScalar),
    );
  }

  /// Copies and deeply freezes [data]. [category] supplies a default only when
  /// the input has no category, without constructing an intermediate map.
  LevitEventEnvelope(Map<String, dynamic> data, {String? category})
      : data = _freeze(data, HashSet<Object>.identity(), category: category)
            as Map<String, dynamic>;

  /// Builds a detached envelope without copying an intermediate root map.
  /// Each field is deeply captured when assigned. The supplied map seals when
  /// [build] returns or throws, so retaining it cannot mutate the envelope.
  /// Returning a different map uses the ordinary defensive-copy constructor.
  factory LevitEventEnvelope.capture(
    Map<String, dynamic> Function(Map<String, dynamic> fields) build, {
    String? category,
  }) {
    final fields = _EnvelopeFields();
    try {
      final result = build(fields);
      if (!identical(result, fields)) {
        return LevitEventEnvelope(result, category: category);
      }
      if (category != null && !fields.containsKey('category')) {
        fields['category'] = category;
      }
      return LevitEventEnvelope._(fields);
    } finally {
      fields._sealed = true;
    }
  }

  /// The session identifier stored under `data['sessionId']`.
  String get sessionId => data['sessionId'] as String;

  /// The monotonic event sequence number stored under `data['seq']`.
  int get seq => data['seq'] as int;

  /// The wire event type stored under `data['type']`.
  String get type => data['type'] as String;

  /// The wire event category stored under `data['category']`.
  String get category => data['category'] as String;

  /// Returns the deeply immutable JSON map backing this envelope.
  Map<String, dynamic> toJson() => data;

  /// Serializes this envelope to a JSON string.
  String encode() => jsonEncode(data);

  static const int _maxNestingDepth = 64;

  static Object? _freeze(
    Object? value,
    Set<Object> active, {
    String? category,
    int depth = 0,
  }) {
    if (depth > _maxNestingDepth) {
      throw const FormatException(
        'Envelope nesting depth exceeds maximum supported limit.',
      );
    }
    if (value == null ||
        value is String ||
        value is bool ||
        (value is num && value.isFinite)) {
      return value;
    }
    if (value is Map<String, dynamic> || value is List) {
      if (!active.add(value)) throw JsonCyclicError(value);
      try {
        if (value is Map<String, dynamic>) {
          final copy = <String, dynamic>{
            if (category != null) 'category': category,
          };
          value.forEach((key, child) {
            copy[key] = _freeze(child, active, depth: depth + 1);
          });
          // The backing copy is private and never escapes independently.
          return UnmodifiableMapView<String, dynamic>(copy);
        }
        return List<Object?>.unmodifiable(
          (value as List)
              .map((item) => _freeze(item, active, depth: depth + 1)),
        );
      } finally {
        active.remove(value);
      }
    }
    // Preserve JSON's custom toJson conversion and rejection semantics for
    // uncommon values, without encoding/decoding ordinary event payloads.
    return _freeze(jsonDecode(jsonEncode(value)), active, depth: depth + 1);
  }
}

const _absent = Object();

/// Whether a value can be compared as a JSON scalar without losing information.
bool isLevitScalar(Object? value) =>
    value == null ||
    value is String ||
    value is bool ||
    value is num && value.isFinite;

final class _StateChangeFields extends UnmodifiableMapBase<String, dynamic> {
  static const _plainKeys = [
    'seq',
    'timestamp',
    'sessionId',
    'reactiveId',
    'name',
    'ownerId',
    'isSensitive',
    'type',
    'oldValue',
    'newValue',
    'valueType',
    'isBatch',
    'category',
  ];
  static const _stackKeys = [..._plainKeys, 'stackTrace'];
  static const _typedKeys = [..._plainKeys, 'typedValue', 'structuredValue'];
  static const _typedStackKeys = [..._typedKeys, 'stackTrace'];
  static const _indices = {
    'seq': 0,
    'timestamp': 1,
    'sessionId': 2,
    'reactiveId': 3,
    'name': 4,
    'ownerId': 5,
    'isSensitive': 6,
    'type': 7,
    'oldValue': 8,
    'newValue': 9,
    'valueType': 10,
    'isBatch': 11,
    'category': 12,
    'typedValue': 13,
    'structuredValue': 14,
    'stackTrace': 15,
  };
  final List<Object?> _values;
  final bool _hasScalar;
  _StateChangeFields(this._values, this._hasScalar);
  @override
  List<String> get keys => _hasScalar
      ? (_values.length == 15 ? _typedKeys : _typedStackKeys)
      : (_values.length == 13 ? _plainKeys : _stackKeys);
  @override
  int get length => _values.length;
  @override
  dynamic operator [](Object? key) {
    final index = _index(key);
    return index == null || index >= _values.length ? null : _values[index];
  }

  int? _index(Object? key) {
    // Callers almost always pass the canonical literal keys.
    final index = _identicalIndex(key) ?? _indices[key];
    if (index == null || index < 13) return index;
    // Scalar fields precede an optional stack trace.
    if (index == 15) return _hasScalar ? 15 : 13;
    return _hasScalar ? index : null;
  }

  static int? _identicalIndex(Object? key) {
    if (identical(key, 'seq')) return 0;
    if (identical(key, 'timestamp')) return 1;
    if (identical(key, 'sessionId')) return 2;
    if (identical(key, 'reactiveId')) return 3;
    if (identical(key, 'name')) return 4;
    if (identical(key, 'ownerId')) return 5;
    if (identical(key, 'isSensitive')) return 6;
    if (identical(key, 'type')) return 7;
    if (identical(key, 'oldValue')) return 8;
    if (identical(key, 'newValue')) return 9;
    if (identical(key, 'valueType')) return 10;
    if (identical(key, 'isBatch')) return 11;
    if (identical(key, 'category')) return 12;
    if (identical(key, 'typedValue')) return 13;
    if (identical(key, 'structuredValue')) return 14;
    if (identical(key, 'stackTrace')) return 15;
    return null;
  }

  @override
  bool containsKey(Object? key) {
    final index = _index(key);
    return index != null && index < _values.length;
  }

  @override
  void forEach(void Function(String, dynamic) action) {
    for (var i = 0; i < _values.length; i++) {
      action(keys[i], _values[i]);
    }
  }
}

// The single-entry `{'value': scalar}` preview without copying a map.
final class _ScalarPreview extends UnmodifiableMapBase<String, Object?> {
  _ScalarPreview(this._value);
  final Object? _value;
  static const _keys = ['value'];
  @override
  Object? operator [](Object? key) => key == 'value' ? _value : null;
  @override
  Iterable<String> get keys => _keys;
  @override
  int get length => 1;
  @override
  bool containsKey(Object? key) => key == 'value';
}

final class _EnvelopeFields extends MapBase<String, dynamic> {
  final Map<String, dynamic> _data = {};
  bool _sealed = false;
  void _checkMutable() {
    if (_sealed) throw UnsupportedError('Captured event fields are immutable.');
  }

  @override
  dynamic operator [](Object? key) => _data[key];
  @override
  void operator []=(String key, dynamic value) {
    _checkMutable();
    _data[key] = value == null ||
            value is String ||
            value is bool ||
            (value is num && value.isFinite)
        ? value
        : LevitEventEnvelope._freeze(value, HashSet<Object>.identity());
  }

  @override
  Iterable<String> get keys => _data.keys;
  @override
  int get length => _data.length;
  @override
  bool containsKey(Object? key) => _data.containsKey(key);
  @override
  void forEach(void Function(String, dynamic) action) => _data.forEach(action);
  @override
  dynamic remove(Object? key) {
    _checkMutable();
    return _data.remove(key);
  }

  @override
  void clear() {
    _checkMutable();
    _data.clear();
  }
}

String _truncateUtf16(String text, int maxLength) {
  var end = maxLength;
  if (end > 0 && end < text.length) {
    final prev = text.codeUnitAt(end - 1);
    final next = text.codeUnitAt(end);
    if (prev >= 0xD800 && prev <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
      end--;
    }
  }
  return text.substring(0, end);
}
