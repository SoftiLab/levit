import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class _Observer implements LevitComputedObserver {
  final notifiers = <LevitReactiveNotifier>[];

  @override
  void addNotifier(LevitReactiveNotifier notifier) => notifiers.add(notifier);

  @override
  void addReactive(LxReactive reactive) {}

  T track<T>(T Function() read) {
    final previous = LxSpi.proxy;
    LxSpi.proxy = this;
    try {
      return read();
    } finally {
      LxSpi.proxy = previous;
    }
  }
}

void main() {
  test('a computed observer receives the computed value, not its sources', () {
    final source = 1.lx;
    final doubled = LxComputed(() => source.value * 2);
    final observer = _Observer();

    expect(observer.track(() => doubled.value), 2);
    expect(observer.notifiers, [same(doubled)]);
  });

  test('a computed observer receives the sources of a failed computation', () {
    final source = 1.lx;
    final checked = LxComputed(() {
      if (source.value == 2) throw StateError('two');
      return source.value;
    });
    source.value = 2;
    final observer = _Observer();

    expect(() => observer.track(() => checked.value), throwsStateError);
    expect(observer.notifiers, contains(same(source)));
    expect(observer.notifiers, isNot(contains(same(checked))));
  });

  test('subscribing right after a read does not compute again', () {
    final source = 1.lx;
    var runs = 0;
    final doubled = LxComputed(() {
      runs++;
      return source.value * 2;
    });
    source.value = 2;
    final before = runs;
    var notified = 0;

    expect(_Observer().track(() => doubled.value), 4);
    doubled.addListener(() => notified++);
    expect(doubled.value, 4);
    expect(runs - before, 1);
    expect(notified, 0);

    source.value = 3;
    expect(notified, 1);
    expect(doubled.value, 6);
  });

  test('subscribing after a source changed computes the new result', () {
    final source = 1.lx;
    final doubled = LxComputed(() => source.value * 2);
    expect(_Observer().track(() => doubled.value), 2);

    source.value = 5;
    doubled.addListener(() {});
    expect(doubled.value, 10);
  });

  test('a source that changes when it is subscribed invalidates the result',
      () {
    final source = _StartingSource();
    final doubled = LxComputed(() => source.value * 2);
    expect(_Observer().track(() => doubled.value), 0);

    doubled.addListener(() {});
    expect(doubled.value, 14);
  });

  test('hasChangedSince compares the current result', () {
    final source = 1.lx;
    final isHigh = LxComputed(() => source.value > 10);
    final result = LxSpi.resultVersion(isHigh);
    expect(LxSpi.hasChangedSince(isHigh, result), isTrue,
        reason: 'an inactive value is not tracked');

    isHigh.addListener(() {});
    expect(LxSpi.hasChangedSince(isHigh, result), isFalse);
    source.value = 2;
    expect(LxSpi.hasChangedSince(isHigh, result), isFalse);
    source.value = 11;
    expect(LxSpi.hasChangedSince(isHigh, result), isTrue);
  });

  test('hasChangedSince reports an object that was returned again', () {
    final revision = 0.lx;
    final items = <int>[];
    final view = LxComputed(() {
      revision();
      return items;
    })
      ..addListener(() {});
    final result = LxSpi.resultVersion(view);
    expect(LxSpi.hasChangedSince(view, result), isFalse);

    items.add(1);
    revision.value++;
    expect(LxSpi.hasChangedSince(view, result), isTrue);
  });

  test('refresh announces an object that changed in place', () {
    final items = <int>[];
    final view = LxComputed(() => items)..addListener(() {});
    final size = LxComputed(() => view.value.length);
    var notified = 0;
    size.addListener(() => notified++);
    expect(size.value, 0);

    items.add(1);
    view.refresh();
    expect(notified, 1);
    expect(size.value, 1);
  });

  test('refresh stays silent when a number stays the same', () {
    final doubled = LxComputed(() => 2);
    var notified = 0;
    doubled.addListener(() => notified++);
    final version = LxSpi.resultVersion(doubled);

    doubled.refresh();
    expect(notified, 0);
    expect(LxSpi.hasChangedSince(doubled, version), isFalse);
  });

  test('a new reader of a failing active value recovers with it', () {
    final source = 1.lx;
    final checked = LxComputed(() {
      if (source.value == 2) throw StateError('two');
      return source.value;
    })
      ..addListener(() {});
    final useChecked = false.lx;
    final reader = LxComputed(() => useChecked.value ? checked.value : 0)
      ..addListener(() {});

    source.value = 2;
    useChecked.value = true;
    expect(() => reader.value, throwsStateError);
    source.value = 3;
    expect(reader.value, 3);
  });
}

class _StartingSource extends LxVar<int> {
  _StartingSource() : super(0);

  @override
  void addListener(void Function() listener) {
    super.addListener(listener);
    value = 7;
  }
}
