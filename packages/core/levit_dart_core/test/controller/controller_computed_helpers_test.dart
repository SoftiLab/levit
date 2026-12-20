import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

class _DerivedController extends LevitController {
  _DerivedController(this._streamController, this._future);

  final StreamController<int> _streamController;
  final Future<String> _future;

  final firstName = 'Ada'.lx;
  final lastName = 'Lovelace'.lx;
  final query = 'dart'.lx;

  late final fullName = lxComputed(
    () => '${firstName()} ${lastName()}',
    name: 'fullName',
  );
  late final searchResult = lxAsyncComputed(
    () async => 'results:${query()}',
    emitWaitingOnRecompute: true,
    name: 'searchResult',
  );
  late final ticks = lxStream(
    () => _streamController.stream,
    initial: 0,
    completionPolicy: LxStreamCompletionPolicy.retain,
    name: 'ticks',
  );
  late final greeting = lxFuture(
    _future,
    initial: 'pending',
    name: 'greeting',
  );
}

void main() {
  group('Controller and store lx shorthands', () {
    test(
      'owns and disposes lxComputed, lxAsyncComputed, lxStream, and lxFuture on controller close',
      () async {
        final streamController = StreamController<int>.broadcast();
        final completer = Completer<String>();
        final scope = Levit.createScope('derived-controller-test');
        final controller = scope.put(
          () => _DerivedController(streamController, completer.future),
        );

        expect(controller.fullName(), 'Ada Lovelace');
        expect(controller.fullName.name, 'fullName');

        controller.firstName.value = 'Grace';
        controller.lastName.value = 'Hopper';
        expect(controller.fullName(), 'Grace Hopper');

        controller.searchResult.addListener(() {});
        expect(await controller.searchResult.wait, 'results:dart');
        controller.query.value = 'levit';
        expect(controller.searchResult.isWaiting, isTrue);
        expect(controller.searchResult.lastValue, 'results:dart');
        expect(await controller.searchResult.wait, 'results:levit');

        expect(controller.ticks.name, 'ticks');
        expect(
            controller.ticks.completionPolicy, LxStreamCompletionPolicy.retain);
        controller.ticks.addListener(() {});
        streamController.add(42);
        await Future<void>.delayed(Duration.zero);
        expect(controller.ticks.status, isA<LxSuccess<int>>());
        expect((controller.ticks.status as LxSuccess<int>).value, 42);

        expect(controller.greeting.name, 'greeting');
        completer.complete('hello');
        expect(await controller.greeting.wait, 'hello');

        await scope.dispose();
        await streamController.close();
        expect(controller.fullName.isDisposed, isTrue);
        expect(controller.searchResult.isDisposed, isTrue);
        expect(controller.ticks.isDisposed, isTrue);
        expect(controller.greeting.isDisposed, isTrue);
      },
    );

    test(
      'creates owned lxComputed, lxAsyncComputed, lxStream, and lxFuture values via LevitRef',
      () async {
        final baseStore = LevitStore((_) => 2.lx);
        final doubledStore = LevitStore((ref) {
          final base = ref.findStore(baseStore);
          return ref.lxComputed(() => base() * 2, name: 'doubled');
        });
        final asyncStore = LevitStore((ref) {
          final doubled = ref.findStore(doubledStore);
          return ref.lxAsyncComputed(
            () async => doubled() + 1,
            emitWaitingOnRecompute: true,
          );
        });
        final streamStore = LevitStore(
          (ref) => ref.lxStream(
            () => Stream.value(7),
            completionPolicy: LxStreamCompletionPolicy.retain,
            name: 'storeStream',
          ),
        );
        final futureStore = LevitStore(
          (ref) => ref.lxFuture(Future.value('done'), name: 'storeFuture'),
        );

        final scope = Levit.createScope('derived-store-test');
        final base = baseStore.findIn(scope);
        final doubled = doubledStore.findIn(scope);
        final asyncValue = asyncStore.findIn(scope);
        final streamValue = streamStore.findIn(scope);
        final futureValue = futureStore.findIn(scope);

        expect(doubled(), 4);
        asyncValue.addListener(() {});
        expect(await asyncValue.wait, 5);
        expect(streamValue.name, 'storeStream');
        streamValue.addListener(() {});
        await Future<void>.delayed(Duration.zero);
        expect((streamValue.status as LxSuccess<int>).value, 7);
        expect(futureValue.name, 'storeFuture');
        expect(await futureValue.wait, 'done');

        base.value = 5;
        expect(doubled(), 10);
        expect(asyncValue.isWaiting, isTrue);
        expect(asyncValue.lastValue, 5);
        expect(await asyncValue.wait, 11);

        await scope.dispose();
        expect(doubled.isDisposed, isTrue);
        expect(asyncValue.isDisposed, isTrue);
        expect(streamValue.isDisposed, isTrue);
        expect(futureValue.isDisposed, isTrue);
      },
    );

    test('store helpers honor the old spelling unless explicitly overridden',
        () async {
      final scope = Levit.createScope('waiting-options');
      addTearDown(scope.dispose);
      final source = 1.lx;
      addTearDown(source.close);
      final store = LevitStore((ref) {
        Future<int> read() async => source();
        return (
          // ignore: deprecated_member_use_from_same_package
          ref.lxAsyncComputed(read, showWaiting: true),
          ref.lxAsyncComputed(
            read,
            emitWaitingOnRecompute: false,
            // ignore: deprecated_member_use_from_same_package
            showWaiting: true,
          ),
        );
      });
      final (legacy, current) = store.findIn(scope);
      legacy.addListener(() {});
      current.addListener(() {});
      await Future.wait([legacy.wait, current.wait]);
      source.value++;
      expect(legacy.isWaiting, isTrue);
      expect(current.isSuccess, isTrue);
      expect(await Future.wait([legacy.wait, current.wait]), [2, 2]);
    });
  });
}
