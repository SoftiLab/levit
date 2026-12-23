import 'dart:async';
import 'dart:math';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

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
}
