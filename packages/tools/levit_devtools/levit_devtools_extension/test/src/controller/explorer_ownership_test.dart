import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/controller/explorer_model.dart';
import 'package:levit_monitor/spi.dart';

void main() {
  test(
      'the default explorer shows owning route widgets and preserves genuinely unowned findings',
      () {
    final state = LevitStateSnapshot();
    state.scopes[2] = LevitScopeModel(id: 2, name: 'Inspection');
    state.variables[7] = LevitReactiveModel(
        id: 7, name: 'routeVisibility', ownerId: 'view:2:LRouteScope#1')
      ..views[10] = 'Consumer';
    state.variables[8] = LevitReactiveModel(id: 8, name: 'loose');
    final model = ExplorerModel(state);
    List<String> rows(ExplorerFilter filter) =>
        model.rows('', filter, 50, {}).map((row) => row.$1.id).toList();
    expect(rows(ExplorerFilter.all),
        ['scope:2', 'view:LRouteScope#1', 'reactive:7', 'reactive:8']);
    expect(rows(ExplorerFilter.unowned), ['reactive:8']);
    expect(
        ExplorerModel.related(
            LevitEventEnvelope({
              'type': 'reactive_dispose',
              'ownerId': 'view:2:LRouteScope#1'
            }),
            {'view:LRouteScope#1'},
            includeChildren: true),
        isTrue);
  });

  test(
      'ownership joins the default registration and distinguishes tagged stores and same-name reactives',
      () {
    final snapshot = LevitStateSnapshot();
    snapshot.scopes[1] = LevitScopeModel(id: 1, name: 'root')
      ..progress = {
        'registrations': [
          {'key': 'Cart#default', 'type': 'Cart', 'permanent': true},
          {
            'key': 'Basket#default',
            'type': 'Basket',
            'aliasOf': 'Cart#default'
          },
          {'key': '_Store#tag1', 'type': '_Store'},
          {'key': '_Store#tag2', 'type': '_Store'},
        ]
      };
    for (final key in ['Cart', '_Store_left', '_Store_right']) {
      snapshot.dependencies['1:$key'] = LevitDependencyModel(
          scopeId: 1,
          key: key,
          isLazy: false,
          isAsync: false,
          isFactory: false,
          status: LevitDependencyStatus.active,
          type: key == 'Cart'
              ? LevitDependencyType.controller
              : LevitDependencyType.store);
    }
    snapshot.variables[11] =
        LevitReactiveModel(id: 11, name: 'count', ownerId: '1:_Store_left');
    snapshot.variables[12] =
        LevitReactiveModel(id: 12, name: 'count', ownerId: '1:_Store_right');
    final model = ExplorerModel(snapshot);
    expect(model.children['scope:1']!.map((n) => n.name),
        unorderedEquals(['Cart', 'Basket', '_Store_left', '_Store_right']));
    expect(model.objects['registration:1:Cart']!.metadata?['permanent'], true);
    expect(model.aliasTarget(model.objects['registration:1:Basket']!),
        'registration:1:Cart');
    expect(model.progressDetails['scope:1']!.length, 2);
    final rows = model.rows(
        '#12', ExplorerFilter.all, 50, {'scope:1'}).map((row) => row.$1.id);
    expect(rows, ['scope:1', 'registration:1:_Store_right', 'reactive:12']);
    expect(
        model.children['registration:1:_Store_left']!.single.id, 'reactive:11');
  });

  test(
      'include children finds retained changes after their reactive has been disposed',
      () {
    final event = LevitEventEnvelope(
        {'type': 'state_change', 'reactiveId': '8', 'ownerId': '1:Cart'});
    expect(
        ExplorerModel.related(event, {'registration:1:Cart'},
            includeChildren: false),
        false);
    expect(
        ExplorerModel.related(event, {'registration:1:Cart'},
            includeChildren: true),
        true);
    expect(ExplorerModel.related(event, {'reactive:8'}, includeChildren: false),
        true);
  });
  test('scope progress appears in the affected scope history', () {
    final event = LevitEventEnvelope({
      'type': 'scope_progress',
      'version': 1,
      'scope': [8, 'child', 0, 0, [], [], []]
    });
    expect(ExplorerModel.related(event, {'scope:8'}, includeChildren: false),
        true);
    expect(ExplorerModel.related(event, {'scope:9'}, includeChildren: true),
        false);
  });
}
