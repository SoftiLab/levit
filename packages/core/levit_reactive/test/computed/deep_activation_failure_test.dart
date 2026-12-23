import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  test('observing a value reports failures of its inputs at any depth', () {
    for (var depth = 1; depth < 140; depth++) {
      final items = List.generate(100, (i) => i).lx;
      var isBroken = false;
      // Values that read many entries run again when they are observed again.
      LxComputed<int> total(String name) => LxComputed(() {
            var sum = 0;
            for (var i = 0; i < items.length; i++) {
              sum += items[i];
            }
            if (isBroken) throw StateError(name);
            return sum;
          });
      final first = total('first'), second = total('second');
      var last = LxComputed(() => first.value + second.value);
      for (var i = 0; i < depth; i++) {
        final previous = last;
        last = LxComputed(() => previous.value);
      }
      var notified = 0;
      void listener() => notified++;
      last.addListener(listener);
      last.removeListener(listener);

      final errors = <Object>[];
      isBroken = true;
      runZonedGuarded(
        () => last.addListener(listener),
        (error, stack) => errors.add(error),
      );
      expect(errors, isNotEmpty, reason: 'depth $depth');
      expect(errors, everyElement(isStateError), reason: 'depth $depth');

      isBroken = false;
      runZonedGuarded(() => items[0] = 10, (error, stack) {});
      expect(last.value, 2 * (4950 + 10), reason: 'depth $depth');
      notified = 0;
      items[1] = 11;
      expect(notified, 1, reason: 'depth $depth');
      expect(last.value, 2 * (4950 + 20), reason: 'depth $depth');
    }
  });
}
