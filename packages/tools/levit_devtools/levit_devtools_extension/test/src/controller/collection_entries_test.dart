import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/controller/explorer_model.dart';
import 'package:levit_monitor/spi.dart';

LevitReactiveModel source(int id, String kind, Object? preview) =>
    LevitReactiveModel(id: id, name: 'field$id')
      ..reactiveKind = kind
      ..structuredValue = {'value': preview};

void main() {
  test('map keys and nested list slots preserve order, paths and null values',
      () {
    final state = LevitStateSnapshot();
    final map = source(1, 'map', {
      'z/a': List<int?>.generate(12, (i) => i == 4 ? null : i),
      'z~1a': false,
      'cut\uD83D': 1,
      '': {},
    });
    state.variables[1] = map;
    final model = ExplorerModel(state);
    final entries = model.children['reactive:1'] ?? fail('Missing map entries');
    expect(entries.map((e) => e.name), ['z/a', 'z~1a', 'cut\uD83D', '""']);
    expect(entries.map((e) => e.id).toSet(), hasLength(4));
    final slots =
        model.children[entries.first.id] ?? fail('Missing list slots');
    expect(slots.map((e) => e.name), List.generate(12, (i) => '[$i]'));
    expect(slots[4].item!.previewType, 'null');
    expect(slots[4].item!.sourceId, 'reactive:1');
    expect(model.path(slots[4]).map((e) => e.name), ['field1', 'z/a', '[4]']);
    expect(
        model.rows('[10]', ExplorerFilter.all, 50, {'reactive:1'}).map(
            (r) => r.$1.name),
        ['field1', 'z/a', '[10]']);
    map.structuredValue = {
      'value': {
        'new': 10,
        'z/a': ['updated']
      }
    };
    final next = ExplorerModel(state);
    expect(next.objects[slots[0].id]?.item?.value, 'updated');
    expect(next.objects.containsKey(slots[4].id), isFalse);
  });

  test(
      'set members follow captured values across reorder and distinguish matching previews',
      () {
    final state = LevitStateSnapshot();
    final set = source(2, 'set', [1, '1', null, 'redacted', 'redacted']);
    state.variables[2] = set;
    final original = ExplorerModel(state).children['reactive:2'] ??
        fail('Missing set members');
    expect(original.map((e) => e.id).toSet(), hasLength(5));
    set.structuredValue = {
      'value': ['1', null, 1]
    };
    final next = ExplorerModel(state);
    expect(next.children['reactive:2']?.map((e) => e.id),
        [original[1].id, original[2].id, original[0].id]);
    expect(next.objects.containsKey(original[3].id), isFalse);
  });

  test(
      'only available collection previews produce entries and redaction removes existing rows',
      () {
    final state = LevitStateSnapshot();
    final list = source(1, 'list', ['first'])
      ..structuredValue = {
        'value': ['first'],
        'truncated': true
      };
    state.variables.addAll({
      1: list,
      2: source(2, 'future', {'state': 'idle'}),
      3: source(3, 'worker', {'runCount': 2}),
      4: source(4, 'map', null)..structuredValue = null,
      5: source(5, 'list', []),
    });
    final model = ExplorerModel(state);
    expect(model.objects.values.where((n) => n.item != null), hasLength(1));
    list.isSensitive = true;
    expect(ExplorerModel(state).objects.values.where((n) => n.item != null),
        isEmpty);
  });
}
