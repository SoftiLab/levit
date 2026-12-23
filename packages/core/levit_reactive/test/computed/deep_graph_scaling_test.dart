import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

/// A chain of [depth] computed values that counts every computation.
class _Chain {
  _Chain(int depth) {
    LxReadable<int> previous = source;
    for (var i = 0; i < depth; i++) {
      final input = previous;
      previous = LxComputed(() {
        runs++;
        final value = input.value;
        if (value == failure) throw StateError('failed');
        return value + 1;
      });
    }
    last = previous;
    runs = 0;
  }

  static const failure = -1;

  final source = LxVar(0);
  late final LxReadable<int> last;
  int runs = 0;
}

void main() {
  void listener() {}

  group('A chain of 50,000 computed values', () {
    const depth = 50000;

    test('computes every value once for each change while observed', () {
      final chain = _Chain(depth);
      chain.last.addListener(listener);
      expect(chain.runs, 0, reason: 'the initial results are still current');

      chain.source.value = 1;
      expect(chain.last.value, depth + 1);
      expect(chain.runs, depth);

      chain.last.removeListener(listener);
      expect(chain.source.hasListener, isFalse);
    });

    test('computes every value once for each change without listeners', () {
      final chain = _Chain(depth);
      chain.source.value = 1;
      expect(chain.last.value, depth + 1);
      expect(chain.last.value, depth + 1);
      expect(chain.runs, depth);
    });

    test('computes every value once when it is observed after a change', () {
      final chain = _Chain(depth);
      chain.source.value = 1;
      chain.last.addListener(listener);
      expect(chain.last.value, depth + 1);
      expect(chain.runs, depth);
    });

    test('is up to date for a read inside a batch', () {
      final chain = _Chain(depth);
      chain.last.addListener(listener);
      Lx.batch(() {
        chain.source.value = 1;
        expect(chain.last.value, depth + 1);
        chain.source.value = 2;
      });
      expect(chain.last.value, depth + 2);
    });

    test('fails and recovers with its source', () {
      final chain = _Chain(depth);
      chain.last.addListener(listener);
      chain.source.value = _Chain.failure;
      expect(() => chain.last.value, throwsStateError);

      chain.source.value = 5;
      expect(chain.last.value, depth + 5);
    });

    test('announces a change to its observer', () {
      final chain = _Chain(depth);
      var seen = 0;
      chain.last.addListener(() => seen = chain.last.value);
      chain.source.value = 3;
      expect(seen, depth + 3);
      chain.source.value = 4;
      expect(seen, depth + 4);
    });
  });

  test('a failing chain computes each value a bounded number of times', () {
    int runsAt(int depth) {
      final chain = _Chain(depth);
      chain.last.addListener(listener);
      chain.source.value = _Chain.failure;
      expect(() => chain.last.value, throwsStateError);
      return chain.runs;
    }

    expect(runsAt(40), lessThanOrEqualTo(2 * 40));
    expect(runsAt(4000), lessThanOrEqualTo(2 * 4000));
  });

  test('a change that leaves an early result equal stops there', () {
    final source = LxVar(1);
    final isPositive = LxComputed(() => source.value > 0);
    var runs = 0;
    LxReadable<Object> previous = isPositive;
    for (var i = 0; i < 1000; i++) {
      final input = previous;
      previous = LxComputed(() {
        runs++;
        return input.value;
      });
    }
    final last = previous..addListener(listener);
    runs = 0;

    source.value = 2;
    expect(last.value, isTrue);
    expect(runs, 0);
    source.value = -2;
    expect(last.value, isFalse);
    expect(runs, 1000);
  });

  test('a stale branch is not computed once the condition changed', () {
    final useDetails = LxVar(true);
    final id = LxVar(1);
    var detailRuns = 0;
    final details = LxComputed(() {
      detailRuns++;
      return id.value * 10;
    });
    final view = LxComputed(() => useDetails.value ? details.value : 0)
      ..addListener(listener);
    detailRuns = 0;

    Lx.batch(() {
      useDetails.value = false;
      id.value = 2;
    });
    expect(view.value, 0);
    expect(detailRuns, 0);
  });
}
