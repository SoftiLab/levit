/// Platform-independent, immutable wire format for the local Levit inspector.
///
/// Exports [LevitEventEnvelope] (deeply frozen JSON wire payloads),
/// [isLevitScalar] (lossless JSON scalar classification) and the internal
/// [LevitBinaryFrame] codec for negotiated WebSocket delivery.
library;

import 'dart:convert';
import 'dart:collection';
import 'dart:math' show min;
import 'dart:typed_data';

part 'src/binary_frame.dart';

/// A deeply immutable JSON-only envelope. No live reactive, dependency, or
/// application object is retained. Redaction must happen before construction,
/// at the producer boundary.
///
/// Rejects cyclic structures ([JsonCyclicError]), nesting deeper than 64
/// levels ([FormatException]), non-finite numbers (`NaN` / `Infinity`), and
/// non-JSON values or non-`String` map keys ([JsonUnsupportedObjectError]).
/// Custom objects exposing `toJson()` are converted via
/// `jsonDecode(jsonEncode(value))` and recursively frozen.
///
/// {@category Middleware & Monitoring}
final class LevitEventEnvelope {
  /// Deeply frozen JSON payload map backing this envelope.
  final Map<String, dynamic> data;
  LevitEventEnvelope._(this.data);

  /// Shared UTF-16 code unit budget for strings in one structured preview.
  static const maxPreviewStringLength = 1024;

  /// Captures a scalar state update using a shared immutable field layout.
  ///
  /// - [oldValue] and [newValue] are stored verbatim and must already be
  ///   redacted by the caller when [isSensitive] is `true`.
  /// - When [isSensitive] is `true` or [typedValue] is omitted, both
  ///   `typedValue` and `structuredValue` are omitted from [data]. Explicitly
  ///   passing `typedValue: null` with `isSensitive: false` records
  ///   `typedValue: null` and `structuredValue: {'value': null}`.
  /// - Non-sensitive `String` values longer than [maxPreviewStringLength]
  ///   (1024 UTF-16 code units) are truncated on UTF-16 surrogate boundaries in
  ///   `structuredValue` (appending `'<truncated>'` and setting
  ///   `'truncated': true`), while `typedValue` remains untruncated for
  ///   inspector comparisons.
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
  ///
  /// Each field is deeply captured when assigned. The supplied `fields` map
  /// seals when [build] returns or throws; mutating it afterward throws
  /// [UnsupportedError]. Returning a different map uses the ordinary
  /// defensive-copy constructor.
  factory LevitEventEnvelope.capture(
    Map<String, dynamic> Function(Map<String, dynamic> fields) build, {
    String? category,
  }) {
    final fields = _EnvelopeFields(category == 'di' ? _DependencyFields() : {});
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
  ///
  /// Throws [TypeError] if `'sessionId'` is missing or not a [String].
  String get sessionId => data['sessionId'] as String;

  /// The monotonic event sequence number stored under `data['seq']`.
  ///
  /// Throws [TypeError] if `'seq'` is missing or not an [int].
  int get seq => data['seq'] as int;

  /// The wire event type stored under `data['type']`.
  ///
  /// Throws [TypeError] if `'type'` is missing or not a [String].
  String get type => data['type'] as String;

  /// The wire event category stored under `data['category']`.
  ///
  /// Throws [TypeError] if `'category'` is missing or not a [String].
  String get category => data['category'] as String;

  /// Returns the deeply immutable JSON map backing this envelope.
  Map<String, dynamic> toJson() => data;

  /// Serializes this envelope to a JSON string.
  String encode() {
    final fields = data;
    return fields is _StateChangeFields ? fields._encode() : jsonEncode(fields);
  }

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
        if ((value as List).isEmpty) return const <Object?>[];
        return List<Object?>.unmodifiable(
          value.map((item) => _freeze(item, active, depth: depth + 1)),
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
///
/// {@category Middleware & Monitoring}
bool isLevitScalar(Object? value) =>
    value == null ||
    value is String ||
    value is bool ||
    value is num && value.isFinite;

final class _StateChangeFields extends UnmodifiableMapBase<String, dynamic> {
  // Encode the keys and punctuation once per layout in map iteration order.
  static final _prefixes = {
    for (final layout in [_plainKeys, _stackKeys, _typedKeys, _typedStackKeys])
      layout: [
        for (var i = 0; i < layout.length; i++)
          '${i == 0 ? '{' : ','}${jsonEncode(layout[i])}:',
      ],
  };

  String _encode() {
    final prefixes = _prefixes[keys]!;
    final out = StringBuffer();
    for (var i = 0; i < _values.length; i++) {
      out.write(prefixes[i]);
      final value = _values[i];
      if (value is _ScalarPreview) {
        out.write('{"value":');
        _writeScalar(out, value._value);
        out.write('}');
      } else if (value is Map) {
        // A truncated preview contains both a value and a truncation flag.
        out.write(jsonEncode(value));
      } else {
        _writeScalar(out, value);
      }
    }
    out.write('}');
    return out.toString();
  }

  static void _writeScalar(StringBuffer out, Object? value) {
    if (value is! String) {
      // Only null, booleans and finite numbers reach this branch.
      out.write(value);
      return;
    }
    // Delegate escaping and surrogate handling to the SDK.
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      if (code < 0x20 || code == 0x22 || code == 0x5c || code >= 0xd800) {
        out.write(jsonEncode(value));
        return;
      }
    }
    out.write('"');
    out.write(value);
    out.write('"');
  }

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

// DI producers append a small, fixed set of fields in wire order. Share
// those keys across retained history. Custom encoders can still use the full
// map API and switch to ordinary storage on the first nonstandard write.
final class _DependencyFields extends UnmodifiableMapBase<String, dynamic> {
  static const _metadata = ['seq', 'timestamp', 'sessionId'];
  static const _scope = [..._metadata, 'scopeId', 'scopeName'];
  static const _binding = [
    ..._scope,
    'key',
    'isLazy',
    'isFactory',
    'isAsync',
    'permanent',
    'isInstantiated',
    'type'
  ];
  static const _standard = [..._binding, 'source', 'category'];
  static const _create = [..._binding, 'category'];
  static const _ready = [
    ..._binding,
    'instance',
    'instanceType',
    'dependencyType',
    'category'
  ];
  static const _progress = [
    ..._metadata,
    'type',
    'version',
    'scope',
    'category'
  ];
  static const _open = [..._scope, 'type', 'parentScopeId', 'category'];
  static const _close = [..._scope, 'type', 'category'];

  List<String> _keys = _standard;
  final _values = List<Object?>.filled(_ready.length, null);
  int _count = 0;

  bool append(String key, Object? value) {
    if (_count == _keys.length) return false;
    if (_keys[_count] != key) {
      // Only switch layouts when the entire prefix matches.
      if (identical(_keys, _standard)) {
        if (_count == _metadata.length && key == 'type') {
          _keys = _progress;
        } else if (_count == _scope.length && key == 'type') {
          _keys = _open;
        } else if (_count == _binding.length && key == 'category') {
          _keys = _create;
        } else if (_count == _binding.length && key == 'instance') {
          _keys = _ready;
        } else {
          return false;
        }
      } else if (identical(_keys, _open) &&
          _count == _scope.length + 1 &&
          key == 'category') {
        _keys = _close;
      } else {
        return false;
      }
    }
    _values[_count++] = value;
    return true;
  }

  int _index(Object? key) => key is String ? _keys.indexOf(key) : -1;

  @override
  dynamic operator [](Object? key) {
    final index = _index(key);
    return index < 0 || index >= _count ? null : _values[index];
  }

  @override
  bool containsKey(Object? key) {
    final index = _index(key);
    return index >= 0 && index < _count;
  }

  @override
  int get length => _count;

  @override
  Iterable<String> get keys =>
      _count == _keys.length ? _keys : _keys.take(_count);

  @override
  void forEach(void Function(String, dynamic) action) {
    for (var i = 0; i < _count; i++) {
      action(_keys[i], _values[i]);
    }
  }
}

final class _EnvelopeFields extends MapBase<String, dynamic> {
  Map<String, dynamic> _data;
  _EnvelopeFields(this._data);
  bool _sealed = false;
  void _checkMutable() {
    if (_sealed) throw UnsupportedError('Captured event fields are immutable.');
  }

  @override
  dynamic operator [](Object? key) => _data[key];
  @override
  void operator []=(String key, dynamic value) {
    _checkMutable();
    final captured = value == null ||
            value is String ||
            value is bool ||
            (value is num && value.isFinite)
        ? value
        : LevitEventEnvelope._freeze(value, HashSet<Object>.identity());
    final fields = _data;
    if (fields is _DependencyFields && fields.append(key, captured)) return;
    _mutable[key] = captured;
  }

  // A builder may retain a live keys view or edit previously written fields.
  Map<String, dynamic> get _mutable {
    if (_data is _DependencyFields) _data = Map.of(_data);
    return _data;
  }

  @override
  Iterable<String> get keys => (_sealed ? _data : _mutable).keys;
  @override
  int get length => _data.length;
  @override
  bool containsKey(Object? key) => _data.containsKey(key);
  @override
  void forEach(void Function(String, dynamic) action) =>
      (_sealed ? _data : _mutable).forEach(action);
  @override
  dynamic remove(Object? key) {
    _checkMutable();
    return _mutable.remove(key);
  }

  @override
  void clear() {
    _checkMutable();
    _mutable.clear();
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
