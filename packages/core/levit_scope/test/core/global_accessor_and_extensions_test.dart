import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class Service {}

void main() {
  test(
      'fork handlers can extend and replace bindings without changing earlier zones',
      () {
    final first = Object(), second = Object(), extra = Object();
    final values = LsSpi.zoneValues(first, 1, second, 2);
    expect(values[first], 1);
    expect(values[second], 2);
    expect(values[extra], isNull);
    final original = Zone.current.fork(zoneValues: values);
    values[extra] = 3;
    expect(values[extra], 3);
    final extended = original.fork(zoneValues: values);
    values[first] = 4;
    values[null] = 5;
    expect(values.keys, [first, second, extra, null]);
    expect(values.remove(second), 2);
    expect(values[first], 4);
    final replaced = extended.fork(zoneValues: values);
    values.clear();
    expect(values, isEmpty);
    expect(original[extra], isNull);
    expect(extended[extra], 3);
    expect(extended[first], 1);
    expect(replaced[first], 4);
    expect(replaced[second], 2);
    expect(replaced[null], 5);
  });

  group('sync scope spi', () {
    group('LsSpi.enterSyncScope and exitSyncScope', () {
      test('binds and restores nested synchronous scopes cleanly', () async {
        final outer = LevitScope.root('outer');
        final inner = outer.createScope('inner');
        outer.put(() => 'outer-value');
        inner.put(() => 'inner-value');

        final prevOuter = LsSpi.enterSyncScope(outer);
        try {
          expect(identical(Ls.currentScope, outer), isTrue);
          expect(Ls.find<String>(), 'outer-value');

          final prevInner = LsSpi.enterSyncScope(inner);
          try {
            expect(identical(Ls.currentScope, inner), isTrue);
            expect(Ls.find<String>(), 'inner-value');
          } finally {
            LsSpi.exitSyncScope(prevInner);
          }

          expect(identical(Ls.currentScope, outer), isTrue);
          expect(Ls.find<String>(), 'outer-value');
        } finally {
          LsSpi.exitSyncScope(prevOuter);
        }

        expect(identical(Ls.currentScope, outer), isFalse);
        await outer.dispose();
      });
    });
  });

  group('ls create scope', () {
    test('Ls.createScope returns a new scope', () async {
      final scope = Ls.createScope('test_scope');
      expect(scope.name, 'test_scope');
      await Ls.reset(force: true);
    });
  });

  test(
      'a tagged factory belongs to the active scope and creates a value per lookup',
      () async {
    final scope = LevitScope.root('feature');
    addTearDown(scope.dispose);
    scope.run(() {
      Ls.putFactory(Service.new, tag: 'item');
      expect(Ls.find<Service>(tag: 'item'),
          isNot(same(Ls.find<Service>(tag: 'item'))));
    });
    expect(Ls.findOrNull<Service>(tag: 'item'), isNull);
  });

  group('ls lazy put proxy', () {
    test('Ls.lazyPut proxies', () async {
      await Ls.reset(force: true);
      Ls.lazyPut(() => 10);
      expect(Ls.isRegistered<int>(), isTrue);
      expect(Ls.isInstantiated<int>(), isFalse);
      expect(Ls.find<int>(), 10);

      await Ls.reset(force: true); // Add reset here

      Ls.lazyPutAsync(() async => 20);
      expect(Ls.isRegistered<int>(), isTrue);
      expect(await Ls.findAsync<int>(), 20);

      expect(await Ls.findOrNullAsync<double>(), isNull);
      await Ls.reset(force: true);
    });
  });

  group('ls methods proxy', () {
    test('Ls methods proxy to active scope', () async {
      await Ls.reset(force: true);
      Ls.put(() => 'Dependency', tag: 'tag');
      expect(Ls.isRegistered<String>(tag: 'tag'), isTrue);
      expect(Ls.isInstantiated<String>(tag: 'tag'), isTrue);

      expect(Ls.find<String>(tag: 'tag'), 'Dependency');
      expect(Ls.findOrNull<String>(tag: 'tag'), 'Dependency');
      expect(Ls.findOrNull<String>(tag: 'missing'), isNull);

      await Ls.delete<String>(tag: 'tag');
      expect(Ls.isRegistered<String>(tag: 'tag'), isFalse);
      await Ls.reset(force: true);
    });
  });

  group('ls registered metadata', () {
    test('Ls.registeredCount and registeredKeys', () async {
      await Ls.reset(force: true);
      expect(Ls.registeredCount, 0);
      expect(Ls.registeredKeys, isEmpty);

      Ls.put(() => 'A');
      expect(Ls.registeredCount, 1);
      expect(Ls.registeredKeys, contains('String'));
      await Ls.reset(force: true);
    });
  });

  group('ls run zone', () {
    test('Ls.run executes in scope zone', () async {
      await Ls.reset(force: true);
      final scope = Ls.createScope('run_test');
      scope.run(() {
        Ls.put(() => 'ZoneDependency');
        expect(Ls.isRegistered<String>(), isTrue);
        expect(scope.isRegisteredLocally<String>(), isTrue);
      });
      expect(Ls.isRegistered<String>(), isFalse);
      await Ls.reset(force: true);
    });
  });

  group('async extensions', () {
    group('Explicit async builder registration', () {
      setUp(() async {
        await Ls.reset(force: true);
      });

      test('Ls.lazyPutAsync registers a lazy async builder', () async {
        final service = Service();
        Future<Service> builder() async => service;

        Ls.lazyPutAsync(builder);
        expect(Ls.isRegistered<Service>(), true);

        final found = await Ls.findAsync<Service>();
        expect(found, service);
      });

      test('Ls.lazyPutAsync registers an async factory', () async {
        Future<Service> builder() async => Service();

        Ls.putFactoryAsync(builder);

        final s1 = await Ls.findAsync<Service>();
        final s2 = await Ls.findAsync<Service>();

        expect(s1, isNot(same(s2)));
      });
    });
  });

  group('put extensions', () {
    group('Explicit builder registration', () {
      setUp(() async {
        await Ls.reset(force: true);
      });

      test('Ls.put constructs a registered service', () {
        Service builder() => Service();
        Ls.put(builder);
        expect(Ls.isRegistered<Service>(), true);
        expect(Ls.find<Service>(), isA<Service>());
      });

      test('Ls.lazyPut defers service construction', () {
        Service builder() => Service();
        Ls.lazyPut(builder);
        expect(Ls.isRegistered<Service>(), true);
        expect(Ls.isInstantiated<Service>(), false);
        expect(Ls.find<Service>(), isA<Service>());
        expect(Ls.isInstantiated<Service>(), true);
      });
    });
  });
}
