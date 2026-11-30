import 'package:levit_monitor/src/iso_timestamp.dart';
import 'package:test/test.dart';

void main() {
  group('Event timestamp text', () {
    test('matches the standard ISO-8601 text for local times', () {
      final times = [
        DateTime(2026, 11, 30, 12, 34, 56),
        DateTime(2026, 11, 30, 12, 34, 56, 7),
        DateTime(2026, 11, 30, 12, 34, 56, 45, 3),
        DateTime(2026, 11, 30, 12, 34, 56, 123, 456),
        DateTime(2026, 11, 30, 12, 34, 56, 999, 999),
        DateTime(2026, 11, 30, 12, 34, 57, 0, 1),
        DateTime(2026, 3, 29, 1, 59, 59, 999, 999),
        DateTime(2026, 3, 29, 3, 0, 0, 0, 10),
        DateTime(1969, 12, 31, 23, 59, 59, 250, 125),
        DateTime(1, 1, 1, 0, 0, 0, 5),
        DateTime.now(),
      ];
      for (final time in times) {
        expect(formatIsoTimestamp(time), time.toIso8601String());
      }
    });

    test('matches the standard ISO-8601 text for UTC times', () {
      final time = DateTime.utc(2026, 11, 30, 12, 34, 56, 123, 456);
      expect(formatIsoTimestamp(time), time.toIso8601String());
    });

    test('repeated times within one second reuse the same prefix', () {
      final first = DateTime(2026, 6, 1, 8, 0, 0, 100);
      final second = DateTime(2026, 6, 1, 8, 0, 0, 900, 9);
      expect(formatIsoTimestamp(first), first.toIso8601String());
      expect(formatIsoTimestamp(second), second.toIso8601String());
      expect(formatIsoTimestamp(first), first.toIso8601String());
    });
  });
}
