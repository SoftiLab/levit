/// Internal timestamp formatting for `levit_monitor` events.
library;

// Local ISO-8601 text changes only with the wall-clock second, including its
// time-zone offset, so events within one second share the formatted prefix.
int _cachedSecond = -1;
String _cachedPrefix = '';

/// Formats [time] exactly as [DateTime.toIso8601String] does.
///
/// Computing the local time-zone offset dominates the standard formatter, so
/// local times reuse the date and time text of the current second.
String formatIsoTimestamp(DateTime time) {
  if (time.isUtc) return time.toIso8601String();
  final micros = time.microsecondsSinceEpoch;
  final second = (micros - micros % 1000000) ~/ 1000000;
  if (second != _cachedSecond) {
    final whole = DateTime.fromMicrosecondsSinceEpoch(second * 1000000);
    final text = whole.toIso8601String();
    // A whole second always ends in ".000".
    _cachedPrefix = text.substring(0, text.length - 4);
    _cachedSecond = second;
  }
  // Time-zone offsets are whole seconds, so the local fraction of a second
  // matches the epoch fraction without computing the offset again.
  final fraction = micros - second * 1000000;
  final ms = fraction ~/ 1000;
  final us = fraction % 1000;
  return '$_cachedPrefix.${_threeDigits(ms)}${us == 0 ? '' : _threeDigits(us)}';
}

String _threeDigits(int n) => n >= 100
    ? '$n'
    : n >= 10
        ? '0$n'
        : '00$n';
