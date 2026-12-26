import 'dart:async';
import 'dart:math';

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

/// Adds [depth] computed values on top of [input] and counts their runs.
class _Chain1 {
  _Chain1(LxReadable<int> input, int depth) {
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

class _Failure implements Exception {}

/// A random graph of computed values next to a plain function for each value.
class _Graph {
  _Graph(this.random) {
    final size = 5 + random.nextInt(8);
    for (var i = 0; i < size; i++) {
      _addNode(i);
    }
  }

  static const _inputs = 10;

  final Random random;
  final sources = List.generate(4, (_) => LxVar(0));
  final items = [0, 0, 0].lx;
  final scores = {'a': 0}.lx;
  // Not reactive, so only a refresh makes a change visible.
  int plain = 0;
  final nodes = <LxComputed<int>>[];
  final eager = <int>{};
  final expected = <int Function()>[];
  final seen = <int, Object>{};
  final listeners = <int, void Function()>{};

  void _addNode(int index) {
    int pick() => random.nextInt(_inputs + index);
    final kind = random.nextInt(8);
    final a = pick(), b = pick(), c = pick();

    int compute(int Function(int) read) {
      switch (kind) {
        case 0:
          return read(a) + 1;
        case 1:
          return read(a) + read(b);
        case 2:
          return read(a).isEven ? read(b) : read(c);
        case 3:
          final value = read(a);
          if (value % 4 == 3) throw _Failure();
          return value + read(b);
        case 4:
          try {
            return read(a) + read(b);
          } on _Failure {
            return read(c) - 1;
          }
        case 5:
          return read(a) > 2 ? 1 : 0;
        case 6:
          return read(a) + plain;
        default:
          return read(a) % 3 + read(b) + read(c);
      }
    }

    int readInput(int input) => switch (input) {
          < 4 => sources[input].value,
          4 || 5 => items[input - 4],
          6 => items.length,
          7 => items.fold(0, (sum, item) => sum + item),
          8 => scores['a'] ?? -1,
          _ => scores.length,
        };
    final isEager = random.nextInt(4) == 0;
    if (isEager) eager.add(index);
    nodes.add(LxComputed(
        () => compute((input) =>
            input < _inputs ? readInput(input) : nodes[input - _inputs].value),
        eager: isEager));
    expected.add(() => compute((input) =>
        input < _inputs ? readInput(input) : expected[input - _inputs]()));
  }

  Object _attempt(int Function() read) {
    try {
      return read();
    } on _Failure {
      return 'failed';
    }
  }

  Object actualOf(int node) => _attempt(() => nodes[node].value);
  Object expectedOf(int node) => _attempt(expected[node]);

  void write() {
    final input = random.nextInt(_inputs);
    final value = random.nextInt(6);
    switch (input) {
      case < 4:
        sources[input].value = value;
      case 4 || 5:
        items[input - 4] = value;
      case 6:
        items.add(value);
      case 7:
        if (items.length > 2) items.removeLast();
      case 8:
        scores['a'] = value;
      case _:
        value.isEven ? scores.remove('a') : scores['b'] = value;
    }
  }

  void step(String reason) {
    final node = random.nextInt(nodes.length);
    switch (random.nextInt(11)) {
      case 0 || 1 || 2:
        write();
      case 3 || 4:
        Lx.batch(() {
          write();
          expect(actualOf(node), expectedOf(node), reason: '$reason, batch');
          write();
        });
      case 5 || 6:
        // The write reports a failure of these, not the listener.
        if (listeners.containsKey(node) || eager.contains(node)) return;
        void listener() => seen[node] = actualOf(node);
        listeners[node] = listener;
        _attempt(() {
          nodes[node].addListener(listener);
          return 0;
        });
        seen[node] = actualOf(node);
      case 7:
        final listener = listeners.remove(node);
        if (listener == null) return;
        nodes[node].removeListener(listener);
        seen.remove(node);
      case 8 || 9:
        expect(actualOf(node), expectedOf(node), reason: reason);
      case 10:
        plain = random.nextInt(4);
        for (final node in nodes) {
          _attempt(() {
            node.refresh();
            return 0;
          });
        }
    }
  }
}

void main() {
  group('deep graph scaling', () {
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
  });

  group('nested deep refresh', () {
    void listener() {}

    // Deep enough that recursion hands over to a list of waiting values.
    const outerDepth = 300;

    for (final innerDepth in [100, 5000]) {
      group('A deep chain that starts reading another of $innerDepth values',
          () {
        late LxVar<int> source;
        late _Chain1 below, inner, above;
        late bool catchesFailure;
        var middleRuns = 0;

        setUp(() {
          catchesFailure = false;
          source = LxVar(0);
          below = _Chain1(source, outerDepth);
          final checked = LxComputed(() {
            final value = source.value;
            if (value < 0) throw StateError('negative');
            return value;
          });
          inner = _Chain1(checked, innerDepth);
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
          above = _Chain1(middle, outerDepth);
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
          final chain = _Chain1(other, 2 * outerDepth);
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
      final chain = _Chain1(other, outerDepth);
      var seen = 0;
      chain.last.addListener(() => seen = chain.last.value);

      final below = _Chain1(source, outerDepth);
      final writer = LxComputed(() {
        final value = below.last.value;
        other.value = value;
        return value + chain.last.value;
      });
      final above = _Chain1(writer, outerDepth)..last.addListener(listener);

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
          reader.dispose();
          throw StateError('input failed');
        });
        reader = LxComputed(() => input.value + 1);
        final chain = _Chain1(reader, depth);
        chain.last.addListener(listener);
        source.value = 1;
        expect(() => chain.last.value, throwsStateError,
            reason: 'depth $depth');
      }
    });

    test('a finished deep update does not keep its values in memory', () async {
      WeakReference<Object> updateAndDrop() {
        final source = LxVar(0);
        final chain = _Chain1(source, outerDepth);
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
  });

  group('random graph consistency', () {
    test('computed values and their observers always match plain functions',
        () async {
      final done = Completer<void>();
      var graphs = 0;
      // Failures of observed values also reach the zone.
      runZonedGuarded(() async {
        for (var seed = 0; seed < 3000; seed++) {
          final _Graph graph;
          try {
            graph = _Graph(Random(seed));
          } on _Failure {
            continue; // A value without a first result can't be created.
          }
          graphs++;
          for (var i = 0; i < 40; i++) {
            try {
              graph.step('graph $seed, step $i');
            } on _Failure {
              // A failing value reports to the code that wrote its source.
            }
            // Lets collections drop entries that nothing observes anymore.
            if (i % 5 == seed % 5) await null;
            for (final MapEntry(key: node, value: seen) in graph.seen.entries) {
              expect(seen, graph.expectedOf(node),
                  reason: 'observer of $node in graph $seed after step $i');
            }
          }
        }
        done.complete();
      }, (error, stack) {
        if (error is! _Failure && !done.isCompleted) {
          done.completeError(error, stack);
        }
      });
      await done.future;
      expect(graphs, greaterThan(1000));
    });

    test('a batch read uses the repaired result of an input that failed', () {
      final source = 0.lx;
      final checked = LxComputed(() {
        if (source.value == 3) throw _Failure();
        return source.value;
      });
      final fallback = LxComputed(() {
        try {
          return checked.value;
        } on _Failure {
          return -1;
        }
      });
      void listener() {}

      source.value = 3;
      try {
        checked.addListener(listener);
      } on _Failure {
        // It has no current result yet.
      }
      fallback.addListener(listener);
      expect(fallback.value, -1);
      Lx.batch(() {
        source.value = 0;
        expect(fallback.value, 0);
      });
      expect(fallback.value, 0);
    });
  });
}
