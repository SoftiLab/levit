import 'package:levit_dart/levit_dart.dart';
import 'package:test/test.dart';

import '../example/main.dart' show SelectionExampleController;

void main() {
  test('example selection notifies observers and closes with its scope',
      () async {
    Levit.enableAutoLinking();
    late LxSet<String> selected;
    final changes = <Set<String>>[];
    await Levit.runInScope<void>(() {
      final controller = Levit.put(() => SelectionExampleController<String>());
      selected = controller.selectedItems;
      final worker = LxWorker(selected, (ids) => changes.add(Set.of(ids)));
      addTearDown(worker.dispose);
      selected.addAll(['apple', 'pear']);
      selected.remove('apple');
      expect(changes, [
        {'apple', 'pear'},
        {'pear'},
      ]);
    }, name: 'fruit_selection');
    expect(selected.isDisposed, isTrue);
  });
}
