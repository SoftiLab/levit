import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test('closed list ignores edits and never invokes mutation callbacks',
      () async {
    final data = [1, 2];
    final list = LxList(initial: data);
    await list.close();
    list.add(3);
    list[0] = 4;
    list.first = 5;
    list.last = 6;
    list.insert(0, 7);
    list.insertAll(0, [1]);
    list.setAll(0, [1]);
    list.setRange(0, 1, [1]);
    list.fillRange(0, 1, 7);
    list.removeRange(0, 1);
    list.replaceRange(0, 1, [2]);
    list.mutate((_) => fail('mutator ran'));
    list.updateValue((_) => fail('update ran'));
    list.assign([1]);
    list.clear();
    expect(list.remove(1), isFalse);
    expect(() => list.removeAt(0), throwsStateError);
    expect(list.removeLast, throwsStateError);
    expect(data, [1, 2]);
  });
  test('closed map and set preserve borrowed backing storage', () async {
    final data = {1: 2};
    final map = LxMap(initial: data);
    final keys = {1};
    final set = LxSet(initial: keys);
    await map.close();
    await set.close();
    map[1] = 3;
    map.addAll({2: 3});
    map.addEntries([const MapEntry(2, 3)]);
    map.assign({});
    map.updateAll((_, __) => fail('update ran'));
    expect(() => map.update(1, (_) => fail('update ran')), throwsStateError);
    expect(
        () => map.putIfAbsent(2, () => fail('builder ran')), throwsStateError);
    expect(map.remove(1), isNull);
    map.clear();
    expect(set.add(2), isFalse);
    expect(set.remove(1), isFalse);
    set.assign({2});
    set.clear();
    expect(data, {1: 2});
    expect(keys, {1});
  });
}
