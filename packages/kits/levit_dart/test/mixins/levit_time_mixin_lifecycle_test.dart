import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class TestTimeController extends LevitController with LevitTimeMixin {}

void main() {
  test('closing a controller stops countdowns left after individual disposal',
      () async {
    final owner = TestTimeController();
    final timers = List.generate(
        24, (_) => owner.startCountdown(duration: const Duration(hours: 1)));
    for (var i = timers.length - 1; i >= 0; i -= 2) {
      await timers[i].dispose();
    }
    final latest = owner.startCountdown(duration: const Duration(hours: 1));
    await owner.onClose();
    expect(latest.remaining.isDisposed, isTrue);
    expect(timers.every((timer) => timer.remaining.isDisposed), isTrue);
  });

  test('time controllers initialize and dispose with their scope', () async {
    await Levit.runInScope<void>(() {
      Levit.put(() => TestTimeController());
    }, name: 'time_mixin_test');
  });
}
