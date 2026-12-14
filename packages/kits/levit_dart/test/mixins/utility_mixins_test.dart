import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

class _TimeController extends LevitController with LevitTimeMixin {}

void _close(_TimeController controller, FakeAsync time) {
  var closed = false;
  unawaited(Future<void>.sync(controller.onClose).then((_) => closed = true));
  time.flushMicrotasks();
  expect(closed, isTrue);
  expect(controller.isDisposed, isTrue);
  expect(time.pendingTimers, isEmpty);
}

void main() {
  const interval = Duration(milliseconds: 10);
  const delay = Duration(milliseconds: 20);

  group('LevitTimeMixin intervals', () {
    test('an interval fires once per tick until cancelled', () {
      fakeAsync((time) {
        final controller = _TimeController()..onInit();
        var count = 0;
        controller.startInterval('tick', interval, (_) => count++);

        time.elapse(const Duration(milliseconds: 9));
        expect(count, 0);
        time.elapse(const Duration(milliseconds: 1));
        expect(count, 1);
        time.elapse(interval * 4);
        expect(count, 5);

        controller.cancelTimer('tick');
        expect(time.pendingTimers, isEmpty);
        time.elapse(interval * 5);
        expect(count, 5);
        _close(controller, time);
      });
    });

    test('closing the controller stops an active interval', () {
      fakeAsync((time) {
        final controller = _TimeController()..onInit();
        var count = 0;
        controller.startInterval('tick', interval, (_) => count++);

        time.elapse(interval * 2);
        expect(count, 2);
        _close(controller, time);
        time.elapse(interval * 5);
        expect(count, 2);
      });
    });
  });

  group('LevitTimeMixin debounce', () {
    test('only the last callback runs after the full delay', () {
      fakeAsync((time) {
        final controller = _TimeController()..onInit();
        final calls = <int>[];
        controller.debounce('id', delay, () => calls.add(1));
        time.elapse(delay ~/ 2);
        controller.debounce('id', delay, () => calls.add(2));

        time.elapse(const Duration(milliseconds: 19));
        expect(calls, isEmpty);
        time.elapse(const Duration(milliseconds: 1));
        expect(calls, [2]);
        expect(time.pendingTimers, isEmpty);
        _close(controller, time);
      });
    });

    test('cancelTimer prevents a pending callback', () {
      fakeAsync((time) {
        final controller = _TimeController()..onInit();
        var runs = 0;
        controller.debounce('id', delay, () => runs++);
        controller.cancelTimer('id');

        expect(time.pendingTimers, isEmpty);
        time.elapse(delay);
        expect(runs, 0);
        _close(controller, time);
      });
    });

    test('closing the controller cancels a pending callback', () {
      fakeAsync((time) {
        final controller = _TimeController()..onInit();
        var runs = 0;
        controller.debounce('id', delay, () => runs++);

        _close(controller, time);
        time.elapse(delay);
        expect(runs, 0);
      });
    });
  });
}
