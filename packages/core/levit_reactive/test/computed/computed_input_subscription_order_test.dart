import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  group('A computed that publishes a result', () {
    test('already follows the collection it read', () {
      final items = [1, 2, 3].lx;
      final count = LxComputed(() => items.length);
      final label = LxComputed(() => '${count.value} items');
      label.addListener(() {});
      items.add(4);
      count.addListener(() => label.value);

      items.add(5);
      items.add(6);

      expect(count.value, 6);
      expect(label.value, '6 items');
    });

    test('sees a write its listener makes to a new input', () {
      final showDetail = false.lx;
      final detail = 1.lx;
      final shown = LxComputed(() => showDetail.value ? detail.value : 0);
      var adjusted = false;
      shown.addListener(() {
        if (shown.value == 1 && !adjusted) {
          adjusted = true;
          detail.value = 7;
        }
      });

      showDetail.value = true;

      expect(shown.value, 7);
    });
  });

  group('A computed that changes its inputs', () {
    test('keeps following an entry that only its old input observed', () {
      final prices = LxMap<String, int>(initial: {'a': 1});
      final discounted = true.lx;
      final discount = LxComputed(() => prices['a']! - 1);
      void keep() {}
      discount.addListener(keep);
      final shown =
          LxComputed(() => discounted.value ? discount.value : prices['a']!);
      shown.addListener(() => shown.value);
      discount.removeListener(keep);

      discounted.value = false;
      prices['a'] = 50;

      expect(shown.value, 50);
      expect(prices.observedChannelCount, 1);
    });

    test('keeps an entry that an input releases while it computes', () async {
      final prices = LxMap<String, int>(initial: {'a': 1});
      final direct = false.lx;
      final price = LxComputed(() => direct.value ? 0 : prices['a']!);
      void keep() {}
      price.addListener(keep);
      final total = LxComputed(
          () => direct.value ? prices['a']! + price.value : price.value);
      void listener() {}
      total.addListener(listener);
      price.removeListener(keep);

      direct.value = true;
      expect(total.value, 1);
      prices['a'] = 10;
      expect(total.value, 10);

      total.removeListener(listener);
      await Future<void>.delayed(Duration.zero);
      expect(prices.observedChannelCount, 0);
    });

    for (final eager in [false, true]) {
      test('handles an input that changes once observed (eager: $eager)', () {
        late final LxVar<int> source;
        source = LxVar(0, onListen: () => source.value = 5);
        final enabled = false.lx;
        final result =
            LxComputed(() => enabled.value ? source.value : -1, eager: eager);
        final seen = <int>[];
        result.addListener(() => seen.add(result.value));

        enabled.value = true;
        expect(result.value, 5);
        expect(seen.last, 5);
        source.value = 6;
        expect(result.value, 6);
      });
    }

    test('shows an async input that starts because it is observed', () async {
      final enabled = false.lx;
      final user = LxAsyncComputed(() async => 'Ada');
      final state = LxComputed(
          () => enabled.value ? '${user.value.runtimeType}' : 'disabled');
      state.addListener(() {});

      enabled.value = true;

      expect(state.value, 'LxWaiting<String>');
      await user.wait;
      expect(state.value, 'LxSuccess<String>');
    });

    test('stays current when a listener fails', () {
      late final LxVar<int> source;
      source = LxVar(0, onListen: () => source.value = 5);
      final enabled = false.lx;
      final result = LxComputed(() => enabled.value ? source.value : -1);
      result.addListener(() {});
      result.addListener(() {
        if (result.value == 0) throw StateError('listener');
      });

      try {
        enabled.value = true;
      } on StateError {
        // Only the final state matters here.
      }
      expect(result.value, 5);
    });
  });

  test('a computed that drops its last observer follows a later one', () {
    final source = 1.lx;
    late final LxComputed<int> result;
    void observer() {}
    var release = false;
    result = LxComputed(() {
      if (release) result.removeListener(observer);
      return source.value;
    });
    result.addListener(observer);
    release = true;
    source.value = 2;
    // Released while it computed, so this read computes again.
    expect(result.value, 2);

    release = false;
    result.addListener(observer);
    expect(result.value, 2);
    source.value = 3;
    expect(result.value, 3);
  });
}
