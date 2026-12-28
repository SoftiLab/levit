import 'package:benchmarks/src/harness/benchmark.dart';
import 'package:benchmarks/src/harness/benchmark_runner.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_support/headless_benchmark_runner.dart';

enum _Failure { none, teardown, runAndTeardown }

class _Benchmark extends Benchmark {
  _Benchmark({this.isUI = false, this.failure = _Failure.teardown});

  @override
  final bool isUI;
  final _Failure failure;

  @override
  String get name => 'runner fixture';
  @override
  String get description => 'Retains failure after all cleanup attempts';
  @override
  BenchmarkImplementation createImplementation(Framework framework) =>
      _Work(failure);
}

class _Work extends BenchmarkImplementation {
  _Work(this.failure);
  final _Failure failure;

  @override
  Future<void> setup() async {}
  @override
  Future<void> run() async {
    if (failure == _Failure.runAndTeardown) throw StateError('run failed');
  }

  @override
  Future<void> teardown() async {
    if (failure != _Failure.none) throw StateError('teardown failed');
  }

  @override
  Widget build(BuildContext context) => const Text('mounted');
}

class _FailingPump extends Fake implements WidgetTester {
  @override
  Future<void> pumpWidget(
    Widget widget, {
    Duration? duration,
    EnginePhase phase = EnginePhase.sendSemanticsUpdate,
    bool wrapWithView = true,
  }) async =>
      throw StateError(widget is SizedBox ? 'unmount failed' : 'mount failed');
}

void main() {
  const framework = Framework.levit;
  final runner = HeadlessBenchmarkRunner(iterations: 2, warmupIterations: 1);
  final ui = _Benchmark(isUI: true);

  test('headless results keep each failure in order', () async {
    final broken = _Benchmark(failure: _Failure.runAndTeardown);
    final logic = await runner.runLogicBenchmark(broken, framework);
    final failedPump = await runner.runUIBenchmark(
      _FailingPump(),
      ui,
      framework,
    );
    const cleanup = ['Teardown:', 'teardown failed'];
    expect(logic.error, stringContainsInOrder(['run failed', ...cleanup]));
    expect(
      failedPump.error,
      stringContainsInOrder([
        'mount failed',
        'Unmount:',
        'unmount failed',
        ...cleanup,
      ]),
    );
  });

  test('headless results keep measured samples and exclude warmups', () async {
    final success = _Benchmark(failure: _Failure.none);
    final result = await runner.runLogicBenchmark(success, framework);
    expect(result.success, isTrue);
    expect(result.error, isNull);
    expect(result.samplesMicros, hasLength(2));
    expect(result.warmupIterations, 1);
    expect(result.implementationLabel, framework.label);
  });

  test('app runner rejects a measured run whose cleanup fails', () async {
    final result = await BenchmarkRunner().runBenchmark(
      _Benchmark(),
      Framework.levit,
      iterations: 1,
      warmupIterations: 0,
    );
    expect(result.success, isFalse);
    expect(result.samplesMicros, isEmpty);
    expect(result.error, contains('teardown failed'));
  });
  test('headless logic runner reports cleanup failure', () async {
    final result = await runner.runLogicBenchmark(_Benchmark(), framework);
    expect(result.success, isFalse);
    expect(result.samplesMicros, isEmpty);
    expect(result.measurement, 'Completed logic work (wall time)');
    expect(result.error, contains('Teardown:'));
  });
  testWidgets('headless UI runner unmounts and reports cleanup failure', (
    tester,
  ) async {
    final result = await runner.runUIBenchmark(tester, ui, framework);
    expect(result.success, isFalse);
    expect(result.samplesMicros, isEmpty);
    expect(
      result.measurement,
      'Widget-test pump wall time (not device rendering)',
    );
    expect(result.error, contains('Teardown:'));
    expect(find.text('mounted'), findsNothing);
  });
}
