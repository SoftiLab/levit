part of 'monitor_library.dart';

String _reactiveKind(LxReactive reactive) => switch (reactive) {
      LxList() => 'list',
      LxMap() => 'map',
      LxSet() => 'set',
      LxWorker() => 'worker',
      LxAsyncComputed() => 'asyncComputed',
      LxComputed() => 'computed',
      LxStream() => 'stream',
      LxFuture() => 'future',
      LxVar() => 'var',
      _ => 'other',
    };

bool _usesScalarLayout(LxReactive source, Object? value) =>
    source is! LxWorker &&
    isLevitScalar(value) &&
    (value is! String || value.length <= _Preview.maxText);

// Display text and structured fields must describe the same traversal, even
// when a collection or its elements are expensive to inspect.
_Preview? _sharedPreview(Object? value, LxReactive source) {
  if (source.isSensitive) return null;
  if (value is LxStatus ||
      value is LxWorkerStat ||
      value is Map ||
      value is Iterable) {
    return _Preview().capture(value);
  }
  return null;
}

String? _displayValue(Object? value, LxReactive source) =>
    _formatValue(value, source, _sharedPreview(value, source));

String? _formatValue(Object? value, LxReactive source, _Preview? preview) {
  if (source.isSensitive) {
    return LevitMonitorEvent._stringify(value, isSensitive: true);
  }
  if (preview != null) {
    // Walk nested values before formatting: status/error objects and nested keys
    // can themselves contain sensitive reactives.
    if (value is LxStatus && preview.value is Map) {
      final fields = preview.value as Map;
      final body = switch (value) {
        LxSuccess() => "${fields['value']}",
        LxError() => "${fields['error']}, lastValue: ${fields['lastValue']}",
        _ => "lastValue: ${fields['lastValue']}",
      };
      return '${value.runtimeType}($body)';
    }
    if (value is LxWorkerStat && preview.value is Map) {
      return value.error == null
          ? value.toString()
          : value.copyWith(error: (preview.value as Map)['error']).toString();
    }
    return preview.value.toString();
  }
  return LevitMonitorEvent._stringify(value);
}

Map<String, dynamic> _inspectionFields(
  LxReactive source,
  Object? value,
  _Preview? captured,
) {
  final worker = source is LxWorker ? source : null;
  return {
    if (worker != null) 'workerSourceId': worker.source.id,
    if (worker != null) 'workerStatisticsEnabled': worker.isMonitoringEnabled,
    if (!source.isSensitive &&
        (worker == null || worker.isMonitoringEnabled) &&
        (isLevitScalar(value) ||
            value is List ||
            value is Set ||
            value is Map ||
            value is LxStatus ||
            value is LxWorkerStat))
      'structuredValue': (captured ?? _Preview().capture(value)).toJson(),
  };
}

/// One budget per preview, shared by keys, strings and all descendants.
final class _Preview {
  static const maxText = LevitEventEnvelope.maxPreviewStringLength;
  late final _active = HashSet<Object>.identity();
  int _items = 64;
  int _text = maxText;
  bool truncated = false;
  Object? value;

  _Preview capture(Object? raw) {
    try {
      value = _visit(raw, 0);
    } catch (_) {
      value = '<unprintable>';
    }
    return this;
  }

  Map<String, Object?> toJson() =>
      {'value': value, if (truncated) 'truncated': true};

  String _cut() {
    truncated = true;
    return '<truncated>';
  }

  Object? _visit(Object? raw, int depth) {
    if (--_items < 0 || depth >= 8) return _cut();
    if (raw is LxReactive) {
      return raw.isSensitive
          ? _visit(LevitMonitor.obfuscate(raw), depth + 1)
          : '<reactive #${raw.id}>';
    }
    if (raw == null || raw is bool || (raw is num && raw.isFinite)) return raw;
    if (raw is LxStatus) {
      return {
        'state': switch (raw) {
          LxIdle() => 'idle',
          LxWaiting() => 'waiting',
          LxSuccess() => 'success',
          LxError() => 'error'
        },
        'hasLastValue': raw.hasLastValue,
        if (raw.hasLastValue) 'lastValue': _visit(raw.lastValue, depth + 1),
        if (raw is LxSuccess) 'value': _visit(raw.value, depth + 1),
        if (raw.hasError) 'error': _visit(raw.errorOrNull, depth + 1),
      };
    }
    if (raw is LxWorkerStat) {
      return {
        'runCount': raw.runCount,
        'lastDurationUs': raw.lastDuration.inMicroseconds,
        'totalDurationUs': raw.totalDuration.inMicroseconds,
        'lastRun': raw.lastRun?.toIso8601String(),
        'isAsync': raw.isAsync,
        'isProcessing': raw.isProcessing,
        'error': raw.error == null
            ? null
            : _visit(LevitMonitor.obfuscate(raw.error), depth + 1)
      };
    }
    if (raw is Map || raw is Iterable) {
      if (!_active.add(raw)) return _cut();
      try {
        if (raw is Map) {
          final result = <String, Object?>{};
          for (final entry in raw.entries) {
            if (_items < 2 || _text <= 0) {
              _cut();
              break;
            }
            final key = _visit(entry.key, depth + 1).toString();
            if (result.containsKey(key)) {
              _cut();
              continue;
            }
            result[key] = _visit(entry.value, depth + 1);
          }
          return result;
        }
        final result = <Object?>[];
        for (final item in raw as Iterable) {
          if (_items <= 0 || _text <= 0) {
            _cut();
            break;
          }
          result.add(_visit(item, depth + 1));
        }
        return result;
      } finally {
        _active.remove(raw);
      }
    }
    final text = raw.toString();
    if (text.length > _text) {
      final prefix = _truncatePreviewUtf16(text, _text);
      _text = 0;
      return prefix + _cut();
    }
    _text -= text.length;
    return text;
  }
}

String _truncatePreviewUtf16(String text, int maxLength) {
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
