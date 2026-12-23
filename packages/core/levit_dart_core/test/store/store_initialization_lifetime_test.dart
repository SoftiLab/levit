import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

class _Reader extends LevitController {
  _Reader(this.input);
  final LevitAsyncStore<int> input;
  late final Future<int> ready;

  @override
  void onInit() {
    super.onInit();
    ready = input.find();
  }
}

void main() {
  const limit = Duration(seconds: 3);
  for (final concurrent in [false, true]) {
    test(
        'circular async stores fail and allow teardown with ${concurrent ? "independent" : "nested"} starts',
        () async {
      final scope = Levit.createScope('lookup');
      final ready = Completer<void>();
      late final LevitAsyncStore<int> first, second;
      first = LevitStore.async((ref) async {
        await ready.future;
        return 1 + await ref.findAsyncStore(second);
      });
      second = LevitStore.async((ref) async {
        await ready.future;
        return ref.findAsyncStore(first);
      });
      final lookups = [
        scope.findAsyncStore(first),
        if (concurrent) scope.findAsyncStore(second)
      ];
      ready.complete();
      await expectLater(Future.wait(lookups).timeout(limit), throwsStateError);
      await scope.dispose().timeout(limit);
    });
  }

  test('circular store reads through controller initialization fail promptly',
      () async {
    final scope = Levit.createScope('nested');
    late final LevitAsyncStore<int> first, second;
    first = LevitStore.async((ref) async {
      return ref.put(() => _Reader(second)).ready;
    });
    second = LevitStore.async((ref) async {
      await Future<void>.value();
      return ref.findAsyncStore(first);
    });
    await expectLater(
        scope.findAsyncStore(first).timeout(limit), throwsStateError);
    await scope.dispose().timeout(limit);
  });

  test('independent builders can await a shared pending store', () async {
    final scope = Levit.createScope('shared');
    final ready = Completer<int>();
    final shared = LevitStore.async((_) => ready.future);
    final readers = List.generate(
        2, (_) => LevitStore.async((ref) async => ref.findAsyncStore(shared)));
    final results =
        Future.wait(readers.map((store) => scope.findAsyncStore(store)));
    ready.complete(42);
    expect(await results, [42, 42]);
    await scope.dispose();
  });

  test(
      'scope waits for failed store cleanup in reverse order and reports cleanup errors',
      () async {
    final scope = Levit.createScope('rollback');
    final gate = Completer<void>();
    final calls = <int>[];
    final buildError = StateError('build');
    final cleanupError = StateError('release');
    final store = LevitStore<int>((ref) {
      ref.onDispose(() {
        calls.add(1);
      });
      ref.onDispose(() async {
        await gate.future;
        calls.add(2);
        throw cleanupError;
      });
      throw buildError;
    });
    expect(() => scope.findStore(store), throwsA(same(buildError)));
    var done = false;
    final closing = expectLater(
        scope.dispose().whenComplete(() => done = true),
        throwsA(
          isA<LevitDisposalException>().having(
              (error) => error.failures.single.error,
              'error',
              same(cleanupError)),
        ));
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    expect(calls, isEmpty);
    gate.complete();
    await closing.timeout(limit);
    expect(calls, [2, 1]);
  });
}
