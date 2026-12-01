import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

/// Runs [body] and returns the errors it reported to its zone.
List<Object> _zoneErrors(void Function() body) {
  final errors = <Object>[];
  runZonedGuarded(body, (error, _) => errors.add(error));
  return errors;
}

void main() {
  group('Listener errors without reactive-error middleware', () {
    test('later listeners of the same value still run', () {
      final value = 0.lx;
      final seen = <String>[];
      value.addListener(() => seen.add('before'));
      value.addListener(() => throw StateError('first'));
      value.addListener(() => seen.add('after'));

      expect(() => value.value = 1, throwsStateError);
      expect(seen, ['before', 'after']);
    });

    test('the writer receives the first error and the zone the rest', () {
      final value = 0.lx;
      value.addListener(() => throw StateError('first'));
      value.addListener(() => throw ArgumentError('second'));

      Object? thrown;
      final reported = _zoneErrors(() {
        try {
          value.value = 1;
        } catch (error) {
          thrown = error;
        }
      });

      expect(thrown, isA<StateError>());
      expect(reported, [isA<ArgumentError>()]);
    });

    test('failures in separate queued values report each error once', () {
      final source = 0.lx;
      final first = LxComputed(() => source.value + 1);
      final second = LxComputed(() => source.value + 2);
      final third = LxComputed(() => source.value + 3);
      first.addListener(() => throw StateError('first'));
      second.addListener(() => throw ArgumentError('second'));
      final thirdValues = <int>[];
      third.addListener(() => thirdValues.add(third.value));

      Object? thrown;
      final reported = _zoneErrors(() {
        try {
          source.value = 1;
        } catch (error) {
          thrown = error;
        }
      });

      expect(thrown, isA<StateError>());
      expect(reported, [isA<ArgumentError>()]);
      expect(thirdValues, [4]);

      for (final value in [first, second, third]) {
        value.close();
      }
    });

    test('a batch delivers every queued value after a failure', () {
      final a = 0.lx;
      final b = 0.lx;
      final c = 0.lx;
      final doubled = LxComputed(() => c.value * 2);
      a.addListener(() => throw StateError('first'));
      b.addListener(() => throw ArgumentError('second'));
      final doubledValues = <int>[];
      doubled.addListener(() => doubledValues.add(doubled.value));

      Object? thrown;
      final reported = _zoneErrors(() {
        try {
          Lx.batch(() {
            a.value = 1;
            b.value = 1;
            c.value = 1;
          });
        } catch (error) {
          thrown = error;
        }
      });

      expect(thrown, isA<StateError>());
      expect(reported, [isA<ArgumentError>()]);
      expect(doubledValues, [2]);

      doubled.close();
    });

    test('listeners stop once a listener disposes the value', () {
      final value = 0.lx;
      final seen = <String>[];
      value.addListener(() => throw StateError('first'));
      value.addListener(value.dispose);
      value.addListener(() => seen.add('after dispose'));

      expect(() => value.value = 1, throwsStateError);
      expect(seen, isEmpty);
    });

    test('a value disposed by its listener skips the remaining ones', () {
      final value = 0.lx;
      final seen = <String>[];
      value.addListener(value.dispose);
      value.addListener(() => seen.add('after dispose'));

      value.value = 1;
      expect(seen, isEmpty);
    });
  });
}
