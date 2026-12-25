import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

/// Adds [depth] computed values on top of [input] and counts their runs.
class _Chain {
  _Chain(LxReadable<int> input, int depth) {
    var previous = input;
    for (var i = 0; i < depth; i++) {
      final below = previous;
      previous = LxComputed(() {
        runs++;
        return below.value + 1;
      });
    }
    last = previous;
    runs = 0;
  }

  late final LxReadable<int> last;
  int runs = 0;
}

void main() {
  void listener() {}

  // Deep enough that recursion hands over to a list of waiting values.
  const outerDepth = 300;

  for (final innerDepth in [100, 5000]) {
    group('A deep chain that starts reading another of $innerDepth values', () {
      late LxVar<int> source;
      late _Chain below, inner, above;
      late bool catchesFailure;
      var middleRuns = 0;

      setUp(() {
        catchesFailure = false;
        source = LxVar(0);
        below = _Chain(source, outerDepth);
        final checked = LxComputed(() {
          final value = source.value;
          if (value < 0) throw StateError('negative');
          return value;
        });
        inner = _Chain(checked, innerDepth);
        // The first run reads one chain only, so the second is not among the
        // inputs that are refreshed ahead of this value.
        final middle = LxComputed(() {
          middleRuns++;
          final value = below.last.value;
          if (source.value == 0) return value;
          try {
            return value + inner.last.value;
          } on StateError {
            if (!catchesFailure) rethrow;
            return value;
          }
        });
        above = _Chain(middle, outerDepth);
        above.last.addListener(listener);
        inner.last.addListener(listener);
        below.runs = inner.runs = above.runs = middleRuns = 0;
      });

      int expected(int value) =>
          (value + outerDepth) + (value + innerDepth) + outerDepth;

      test('computes every value of both chains once', () {
        source.value = 1;
        expect(above.last.value, expected(1));
        expect(
          [below.runs, inner.runs, middleRuns, above.runs],
          [outerDepth, innerDepth, 1, outerDepth],
        );

        source.value = 2;
        expect(above.last.value, expected(2));
        expect(
          [below.runs, inner.runs, middleRuns, above.runs],
          [2 * outerDepth, 2 * innerDepth, 2, 2 * outerDepth],
        );
      });

      test('continues when it handles a failure of that chain', () {
        catchesFailure = true;
        source.value = -1;
        expect(above.last.value, -1 + 2 * outerDepth);
        expect([below.runs, above.runs], [outerDepth, outerDepth]);

        source.value = 3;
        expect(above.last.value, expected(3));
      });

      test('fails and recovers with that chain', () {
        source.value = -1;
        expect(() => above.last.value, throwsStateError);
        expect(() => inner.last.value, throwsStateError);
        expect(below.last.value, -1 + outerDepth);

        source.value = 4;
        expect(above.last.value, expected(4));
      });

      test('leaves other deep chains correct after a failure', () {
        final other = LxVar(0);
        final chain = _Chain(other, 2 * outerDepth);
        chain.last.addListener(listener);

        source.value = -1;
        expect(() => above.last.value, throwsStateError);
        other.value = 5;
        expect(chain.last.value, 5 + 2 * outerDepth);
        expect(chain.runs, 2 * outerDepth);
      });
    });
  }

  test('deep values with several stale inputs compute each input once', () {
    final source = LxVar(1);
    var runs = 0;
    LxReadable<int> left = source, right = source;
    for (var i = 0; i < outerDepth; i++) {
      final a = left, b = right;
      left = LxComputed(() {
        runs++;
        return (a.value + b.value) % 1009;
      });
      right = LxComputed(() {
        runs++;
        return (a.value - b.value + i) % 1009;
      });
    }
    final result = LxComputed(() => left.value * 10000 + right.value)
      ..addListener(listener);
    runs = 0;

    int plain(int value) {
      var a = value, b = value;
      for (var i = 0; i < outerDepth; i++) {
        (a, b) = ((a + b) % 1009, (a - b + i) % 1009);
      }
      return a * 10000 + b;
    }

    source.value = 7;
    expect(result.value, plain(7));
    expect(runs, lessThanOrEqualTo(2 * outerDepth));
    source.value = 8;
    expect(result.value, plain(8));
  });

  test('a write inside a deep computation reaches other deep chains', () {
    final source = LxVar(0), other = LxVar(0);
    final chain = _Chain(other, outerDepth);
    var seen = 0;
    chain.last.addListener(() => seen = chain.last.value);

    final below = _Chain(source, outerDepth);
    final writer = LxComputed(() {
      final value = below.last.value;
      other.value = value;
      return value + chain.last.value;
    });
    final above = _Chain(writer, outerDepth)..last.addListener(listener);

    source.value = 1;
    final written = 1 + outerDepth;
    expect(above.last.value, written + (written + outerDepth) + outerDepth);
    expect(chain.last.value, written + outerDepth);
    expect(seen, written + outerDepth);
  });

  test('an input that closes its reader and fails reports its own error', () {
    for (final depth in [5, outerDepth]) {
      final source = LxVar(0);
      late final LxComputed<int> reader;
      final input = LxComputed(() {
        if (source.value == 0) return 0;
        reader.close();
        throw StateError('input failed');
      });
      reader = LxComputed(() => input.value + 1);
      final chain = _Chain(reader, depth);
      chain.last.addListener(listener);
      source.value = 1;
      expect(() => chain.last.value, throwsStateError, reason: 'depth $depth');
    }
  });

  test('a finished deep update does not keep its values in memory', () async {
    WeakReference<Object> updateAndDrop() {
      final source = LxVar(0);
      final chain = _Chain(source, outerDepth);
      chain.last.addListener(listener);
      source.value = 1;
      expect(chain.last.value, 1 + outerDepth);
      return WeakReference(chain.last);
    }

    final dropped = updateAndDrop();
    // Allocating makes the VM collect garbage sooner or later.
    for (var i = 0; i < 500 && dropped.target != null; i++) {
      List.generate(100, (_) => List.filled(1000, i));
      await Future<void>.delayed(Duration.zero);
    }
    expect(dropped.target, isNull);
  });
}
