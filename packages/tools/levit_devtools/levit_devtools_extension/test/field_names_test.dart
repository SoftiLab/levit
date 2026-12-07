import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/field_names.dart';
import 'package:levit_monitor/spi.dart';
import 'package:vm_service/vm_service.dart' as vm;

void main() {
  test('only unambiguous initialized fields receive local display names',
      () async {
    final names = await inferFieldNames({
      'expired': {'3': 4},
      'owner': {'11': 1, '22': 2, '33': 3, '44': 5, 'null': 6},
      'other': {'55': 5},
    }, (id) async {
      if (id == 'expired') throw StateError('expired');
      if (id == 'other') {
        return vm.Instance.parse({
              'type': 'Instance',
              'id': id,
              'kind': 'PlainInstance',
              'class': {'type': '@Class', 'name': 'Other', 'id': 'other'},
              'fields': [
                {
                  'name': 'duplicate',
                  'value': {
                    'type': '@Instance',
                    'kind': 'PlainInstance',
                    'id': 'objects/duplicate',
                    'identityHashCode': 55
                  }
                }
              ],
            }) ??
            (throw StateError('Invalid VM fixture'));
      }
      return vm.Instance.parse({
            'type': 'Instance',
            'id': id,
            'kind': 'PlainInstance',
            'class': {'type': '@Class', 'name': 'Cart', 'id': 'cart'},
            'fields': [
              for (final f in {
                'count': 11,
                'alias': 22,
                'aliased': 22,
                'shared': 44,
              }.entries)
                {
                  'name': f.key,
                  'value': {
                    'type': '@Instance',
                    'kind': 'PlainInstance',
                    'id': 'objects/${f.key}',
                    'identityHashCode': f.value
                  }
                },
              {
                'name': 'missingHash',
                'value': {
                  'type': '@Instance',
                  'kind': 'PlainInstance',
                  'id': 'objects/missingHash',
                }
              },
              {
                'name': 'lazy',
                'value': {'type': 'Sentinel', 'kind': 'NotInitialized'}
              }
            ],
          }) ??
          (throw StateError('Invalid VM fixture'));
    });
    expect(names, {1: 'Cart.count'});
    final model = LevitReactiveModel(id: 1, name: '?')..inferredName = names[1];
    expect(model.displayName, 'Cart.count');
    expect(model.toJson().toString(), isNot(contains('Cart.count')));
    model.name = 'explicit';
    expect(model.displayName, 'explicit');
  });
}
