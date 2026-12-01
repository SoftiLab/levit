import 'package:levit_dart_core/levit_testing.dart';
import 'package:test/test.dart';

void main() {
  group('Named LevitStore and scope lookup ergonomics', () {
    test(
      'named stores format toString and scope keys while keeping variant tags opaque',
      () async {
        final testScope = LevitTestScope(name: 'named_stores');
        addTearDown(testScope.close);

        final unnamed = LevitStore<int>((_) => 1);
        final named = LevitStore<int>((_) => 2, name: 'counter');
        final unnamedAsync = LevitStore.async<String>((_) async => 'a');
        final namedAsync = LevitStore.async<String>(
          (_) async => 'b',
          name: 'profile',
        );

        expect(unnamed.name, isNull);
        expect(unnamed.toString(), startsWith('LevitStore<int>(id: '));
        expect(named.name, 'counter');
        expect(named.toString(), 'LevitStore<int>(counter)');

        expect(unnamedAsync.name, isNull);
        expect(
          unnamedAsync.toString(),
          startsWith('LevitAsyncStore<String>(id: '),
        );
        expect(namedAsync.name, 'profile');
        expect(namedAsync.toString(), 'LevitAsyncStore<String>(profile)');

        expect(testScope.scope.findStore(named), 2);
        expect(testScope.scope.findStore(named, tag: 'secret-variant'), 2);
        expect(await testScope.scope.findAsyncStore(namedAsync), 'b');

        final keys = testScope.scope.registeredKeys.join(',');
        expect(keys, contains('store:counter#'));
        expect(keys, contains('store:profile#'));
        expect(keys, isNot(contains('secret-variant')));
      },
    );

    test(
      'LevitTestScope forwards DI registration, resolution, and store lookup shortcuts',
      () async {
        final testScope = LevitTestScope(name: 'test_scope_shortcuts');
        addTearDown(testScope.close);

        final counterStore = LevitStore<LxInt>(
          (_) => 5.lx,
          name: 'counterStore',
        );
        final greetingStore = LevitStore.async<String>(
          (_) async => 'hi',
          name: 'greetingStore',
        );

        expect(testScope.findOrNull<int>(), isNull);
        expect(await testScope.findOrNullAsync<double>(), isNull);

        expect(testScope.put<int>(() => 42), 42);
        expect(testScope.find<int>(), 42);
        expect(testScope.findOrNull<int>(), 42);

        var lazyBuilds = 0;
        testScope.lazyPut<String>(() {
          lazyBuilds++;
          return 'lazy-$lazyBuilds';
        });
        expect(lazyBuilds, 0);
        expect(testScope.find<String>(), 'lazy-1');
        expect(lazyBuilds, 1);

        testScope.lazyPutAsync<double>(() async => 3.5);
        expect(await testScope.findAsync<double>(), 3.5);
        expect(await testScope.findOrNullAsync<double>(), 3.5);

        expect(testScope.findStore(counterStore)(), 5);
        expect(await testScope.findAsyncStore(greetingStore), 'hi');
      },
    );
  });
}
