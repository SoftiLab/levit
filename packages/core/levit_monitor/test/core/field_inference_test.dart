import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

class _Owner extends LevitController {}

void main() {
  test('only unnamed non-sensitive owned fields qualify for debug hints',
      () async {
    const enabled = bool.fromEnvironment('LEVIT_INFER_NAMES') &&
        !bool.fromEnvironment('dart.vm.product') &&
        !bool.fromEnvironment('dart.vm.profile');
    expect(LevitMonitorMiddleware.debugFieldOwners(), isEmpty);
    await LevitMonitor.attach(transport: LevitMultiTransport([]));
    addTearDown(LevitMonitor.detach);
    addTearDown(() => Levit.reset(force: true));
    final owner = Levit.put(_Owner.new);
    final field = owner.own(1.lx);
    owner.own(2.lxVar(name: 'explicit'));
    owner.own(3.lxVar(isSensitive: true));
    owner.own(4.lx)..ownerId = 'other';
    final unowned = 5.lx;
    addTearDown(unowned.dispose);
    final hidden = Levit.put(_Owner.new, tag: 'hidden');
    hidden.own(6.lxVar(isSensitive: true));

    final hints = LevitMonitorMiddleware.debugFieldOwners();
    if (enabled) {
      expect(hints, {
        owner: {identityHashCode(field): field.id},
      });
    } else {
      expect(hints, isEmpty);
    }
    await Levit.delete<_Owner>();
    expect(LevitMonitorMiddleware.debugFieldOwners(), isEmpty);
  });

  test('explicit labels take precedence over inspector-local names and IDs',
      () {
    final model = LevitReactiveModel(id: 7, name: '?');
    expect(model.displayName, 'anonymous · reactive #7');
    model.inferredName = 'balance';
    expect(model.displayName, 'balance');
    expect(model.toJson().values, isNot(contains('balance')));
    model.name = 'total';
    expect(model.displayName, 'total');
  });
}
