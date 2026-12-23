import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class _User {
  const _User(this.name);

  final String name;
}

int _failsAtFour(int value) =>
    value == 4 ? throw StateError('four') : value * 10;

void main() {
  group('a computed value that reads a failing eager computed value', () {
    final variants = <String, LxComputed<int> Function(LxVar<int>)>{
      'select': (source) => source.select(_failsAtFour),
      'eager': (source) =>
          LxComputed(() => _failsAtFour(source.value), eager: true),
    };
    for (final MapEntry(key: name, value: create) in variants.entries) {
      test('reports the error of $name instead of its old result', () {
        final source = 1.lx;
        final failing = create(source);
        final label = LxComputed(() => 'v${failing.value}');
        final seen = <String>[];
        label.addListener(() {
          try {
            seen.add(label.value);
          } on StateError {
            seen.add('error');
          }
        });

        source.value = 4;
        expect(() => label.value, throwsStateError);
        source.value = 5;
        expect(label.value, 'v50');
        expect(seen, ['error', 'v50']);
      });

      test('recovers when $name returns to its result before the failure', () {
        final source = 1.lx;
        final failing = create(source);
        final label = LxComputed(() {
          try {
            return 'v${failing.value}';
          } on StateError {
            return 'error';
          }
        });
        final seen = <String>[];
        label.addListener(() => seen.add(label.value));

        source.value = 4;
        source.value = 1;
        expect(seen, ['error', 'v10']);
      });

      test('reports the error of $name after a batch', () async {
        final source = 1.lx;
        final failing = create(source);
        final label = LxComputed(() => 'v${failing.value}');
        var notified = 0;
        label.addListener(() => notified++);

        Lx.batch(() => source.value = 4);
        expect(() => label.value, throwsStateError);
        expect(notified, 1);
        Lx.batch(() {
          source.value = 1;
          expect(label.value, 'v10');
        });
        expect(notified, 2);
        // An invalidated value stays silent until it is read.
        expect(label.value, 'v10');

        await Lx.batchAsync(() async => source.value = 4);
        expect(() => label.value, throwsStateError);
        expect(notified, 3);
      });
    }

    test('recovers when the same object is selected again', () {
      const ana = _User('Ana');
      final users = {'current': ana}.lx;
      final current = users.select((users) => users['current'] as _User);
      final title = LxComputed(() {
        try {
          return current.value.name;
        } on TypeError {
          return 'signed out';
        }
      });
      final seen = <String>[];
      title.addListener(() => seen.add(title.value));

      users.remove('current');
      users['current'] = ana;
      expect(seen, ['signed out', 'Ana']);
    });

    test('leaves the write of the source undisturbed', () {
      final user = LxVar<_User?>(const _User('Ana'));
      final name = user.select((user) => user!.name);
      final title = LxComputed(() => 'Hi ${name.value}');
      title.addListener(() {});

      user.value = null;
      expect(() => title.value, throwsA(isA<TypeError>()));
      user.value = const _User('Ana');
      expect(title.value, 'Hi Ana');
    });
  });

  test('an async computed value runs again when its eager input fails',
      () async {
    final source = 1.lx;
    final failing = source.select(_failsAtFour);
    final result = LxComputed.async(() async => failing.value);
    result.addListener(() {});
    expect(await result.wait, 10);

    source.value = 4;
    await expectLater(result.wait, throwsStateError);
    source.value = 1;
    expect(await result.wait, 10);
  });

  test('a reader added by an integration is notified until it is removed', () {
    final source = 1.lx;
    final failing = source.select(_failsAtFour);
    var notified = 0;
    void reader() => notified++;
    LxSpi.addReader(failing, reader);

    source.value = 4;
    expect(notified, 1);
    expect(() => failing.value, throwsStateError);
    source.value = 1;
    expect(notified, 2);

    LxSpi.removeReader(failing, reader);
    expect(failing.hasListener, isFalse);
    source.value = 2;
    expect(notified, 2);
  });

  test('a plain listener still receives the failure at the write', () {
    final source = 1.lx;
    final failing = source.select(_failsAtFour);
    var notified = 0;
    failing.addListener(() => notified++);

    expect(() => source.value = 4, throwsStateError);
    expect(notified, 0);
    source.value = 1;
    expect(notified, 0);
    source.value = 2;
    expect(notified, 1);
  });

  test('a plain listener left behind by a reader receives the failure', () {
    final source = 1.lx;
    final failing = source.select(_failsAtFour);
    final label = LxComputed(() => 'v${failing.value}');
    void listener() {}
    label.addListener(listener);
    label.removeListener(listener);
    failing.addListener(listener);

    expect(() => source.value = 4, throwsStateError);
  });

  test('a reader and a plain listener both learn about the failure', () {
    final source = 1.lx;
    final failing = source.select(_failsAtFour);
    final label = LxComputed(() => 'v${failing.value}');
    label.addListener(() {});
    failing.addListener(() {});

    expect(() => source.value = 4, throwsStateError);
    expect(() => label.value, throwsStateError);
  });

  test('a listener error does not hide the failure from the write', () {
    final zoneErrors = <Object>[];
    runZonedGuarded(() {
      final source = 1.lx;
      final failing = source.select(_failsAtFour);
      final label = LxComputed(() => 'v${failing.value}');
      label.addListener(() {});
      failing.addListener(() => throw ArgumentError('listener'));

      expect(() => source.value = 4, throwsStateError);
      expect(() => label.value, throwsStateError);
    }, (error, _) => zoneErrors.add(error));
    expect(zoneErrors, [isArgumentError]);
  });

  test('a stream subscriber does not hide the failure from a reader', () async {
    final source = 1.lx;
    final failing = LxComputed(() => _failsAtFour(source.value));
    final label = LxComputed(() => 'v${failing.value}');
    label.addListener(() {});
    final subscription = failing.stream.listen((_) {});

    expect(() => source.value = 4, throwsStateError);
    expect(() => label.value, throwsStateError);
    await subscription.cancel();
  });
}
