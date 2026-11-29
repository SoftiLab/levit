import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';
import 'package:levit_monitor/spi.dart';

class FakeLevitStoreInstance {}

class _Controller extends LevitController {}

void main() {
  group('Snapshot dependency type reconstruction', () {
    test('real sync and async store holders keep their keys and ownership',
        () async {
      Levit.enableAutoLinking();
      await LevitMonitor.attach(transport: LevitMultiTransport([]));
      addTearDown(LevitMonitor.detach);
      final scope = Levit.createScope('store-test');
      addTearDown(scope.dispose);
      scope.put(_Controller.new);
      scope.put(Object.new);
      final count = LevitStore((_) => 0.lx.named('same')).findIn(scope);
      final other =
          await LevitStore.async((_) async => 1.lx.named('same')).findIn(scope);
      final snapshot = LevitStateSnapshot()
        ..applyEvent(
            LevitSnapshotEvent(sessionId: 's', state: LevitMonitor.snapshot!));
      expect(
          snapshot.dependencies.values.map((d) => d.type),
          unorderedEquals([
            LevitDependencyType.store,
            LevitDependencyType.store,
            LevitDependencyType.controller,
            LevitDependencyType.other
          ]));
      expect(count.ownerId, isNot(other.ownerId));
      for (final v in [count, other]) {
        final nodes = snapshot.inspectDependencies(
            anchor: 'reactive:${v.id}')['nodes'] as List;
        expect(nodes.single, containsPair('id', 'registration:${v.ownerId}'));
        expect(nodes.single, containsPair('kind', 'store'));
      }
    });
    test('snapshot events restore controller dependency types', () {
      final snapshot = LevitStateSnapshot();
      final data = {
        'scopes': [
          {'id': 1, 'name': 'root'},
        ],
        'dependencies': [
          {
            'scopeId': 1,
            'key': 'MyService',
            'isLazy': false,
            'isFactory': false,
            'isAsync': false,
            'status': 'active',
            'type': 'controller',
            'value': 'Instance',
          },
        ],
        'variables': [],
      };

      snapshot.applyEvent(LevitSnapshotEvent(sessionId: 'abc', state: data));

      final dep = snapshot.dependencies['1:MyService'];
      expect(dep?.type, LevitDependencyType.controller);
    });

    test('services with store-like names remain ordinary dependencies', () {
      final snapshot = LevitStateSnapshot();
      final instance = FakeLevitStoreInstance();

      final sid = 'test-session';
      final info = LevitDependency(isLazy: false, isFactory: false);

      snapshot.applyEvent(
        LevitDependencyRegisterEvent(
          sessionId: sid,
          scopeId: 1,
          scopeName: 's1',
          key: 'MyState',
          info: info,
          source: 'test',
        ),
      );

      snapshot.applyEvent(
        LevitDependencyInstanceReadyEvent(
          sessionId: sid,
          scopeId: 1,
          scopeName: 's1',
          key: 'MyState',
          info: info,
          instance: instance,
        ),
      );

      final dep = snapshot.dependencies['1:MyState'];
      expect(dep?.type, LevitDependencyType.other);
    });
  });
}
