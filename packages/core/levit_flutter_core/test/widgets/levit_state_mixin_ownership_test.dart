import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _TrackingNotifier extends ChangeNotifier {
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

mixin _SuperDisposeProbe<W extends StatefulWidget> on State<W> {
  bool superDisposed = false;

  @override
  void dispose() {
    superDisposed = true;
    super.dispose();
  }
}

class _Owner extends StatefulWidget {
  const _Owner({this.onInit});

  final void Function(_OwnerState state)? onInit;

  @override
  State<_Owner> createState() => _OwnerState();
}

class _OwnerState extends State<_Owner>
    with _SuperDisposeProbe, LevitStateMixin {
  late final count = own(0.lx);
  late final doubled = lxComputed(() => count() * 2);
  late final notifier = own(_TrackingNotifier());

  @override
  void initState() {
    super.initState();
    widget.onInit?.call(this);
  }

  @override
  Widget build(BuildContext context) => LWatch(
        () => Text('${doubled()}', textDirection: TextDirection.ltr),
      );
}

class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  late final spin = own(
    AnimationController(vsync: this, duration: const Duration(seconds: 1)),
  );

  @override
  void initState() {
    super.initState();
    spin.repeat();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: spin, child: const SizedBox.shrink());
}

void main() {
  tearDown(() => Levit.reset(force: true));

  group('LevitStateMixin ownership', () {
    testWidgets('owned computations retain the last value while recomputing',
        (tester) async {
      await tester.pumpWidget(const _Owner());
      final state = tester.state<_OwnerState>(find.byType(_Owner));
      Future<int> read() async => state.count();
      final current = state.lxAsyncComputed(read, emitWaitingOnRecompute: true);
      // ignore: deprecated_member_use_from_same_package
      final legacy = state.lxAsyncComputed(read, showWaiting: true);
      final quiet = state.lxAsyncComputed(
        read,
        emitWaitingOnRecompute: false,
        // ignore: deprecated_member_use_from_same_package
        showWaiting: true,
      );
      final values = [current, legacy, quiet];
      for (final value in values) {
        value.addListener(() {});
      }
      await tester.pump();
      state.count.value = 1;
      for (final value in [current, legacy]) {
        expect(value.isWaiting, isTrue);
        expect(value.lastValue, 0);
      }
      expect(quiet.isSuccess, isTrue);
      await tester.pump();
      for (final value in values) {
        expect(value.requireValue, 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      for (final value in values) {
        expect(value.isDisposed, isTrue);
      }
    });

    testWidgets(
        'async helpers close and listenable adapters release borrowed sources',
        (tester) async {
      late _OwnerState state;
      final source = 2.lx;
      addTearDown(source.close);
      await tester.pumpWidget(_Owner(onInit: (s) => state = s));
      final computed = state.lxAsyncComputed(() async => source() * 2);
      final stream = state.lxStream(() => const Stream<int>.empty());
      final future = state.lxFuture(Future.value(3));
      final listenable = state.lxValueListenable(source)..addListener(() {});
      expect(listenable.value, 2);
      expect(source.hasListener, isTrue);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(computed.isDisposed, isTrue);
      expect(stream.isDisposed, isTrue);
      expect(future.isDisposed, isTrue);
      expect(listenable.isDisposed, isTrue);
      expect(source.isDisposed, isFalse);
      expect(source.hasListener, isFalse);
    });

    testWidgets('reports asynchronous failures after the state unmounts',
        (tester) async {
      final failure = StateError('release failed');
      late _OwnerState state;
      await tester.pumpWidget(_Owner(onInit: (s) {
        state = s;
        s.own(Object(), dispose: (_) async {
          await Future<void>.delayed(const Duration(seconds: 1));
          throw failure;
        });
      }));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(state.superDisposed, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), same(failure));
    });

    testWidgets('closes owned reactives and computed values on dispose',
        (tester) async {
      late _OwnerState state;
      await tester.pumpWidget(_Owner(onInit: (s) => state = s));

      state.count.value = 2;
      await tester.pump();
      expect(find.text('4'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(state.count.isDisposed, isTrue);
      expect(state.doubled.isDisposed, isTrue);
    });

    testWidgets('disposes owned ChangeNotifiers without a callback',
        (tester) async {
      late _OwnerState state;
      await tester.pumpWidget(
        _Owner(
          onInit: (s) {
            state = s;
            expect(s.notifier.disposed, isFalse);
          },
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());

      expect(state.notifier.disposed, isTrue);
      expect(state.superDisposed, isTrue);
    });

    testWidgets(
        'disposes an owned running AnimationController before the ticker check',
        (tester) async {
      await tester.pumpWidget(const _Spinner());
      final state = tester.state<_SpinnerState>(find.byType(_Spinner));
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.spin.isAnimating, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());

      expect(tester.takeException(), isNull);
      expect(() => state.spin.forward(), throwsAssertionError);
    });

    testWidgets('releases owned resources in reverse ownership order',
        (tester) async {
      final order = <String>[];
      await tester.pumpWidget(
        _Owner(
          onInit: (s) {
            s.own(() => order.add('first'));
            s.own(() => order.add('second'));
          },
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());

      expect(order, ['second', 'first']);
    });

    testWidgets('throws StateError when owning after dispose', (tester) async {
      late _OwnerState state;
      await tester.pumpWidget(_Owner(onInit: (s) => state = s));
      await tester.pumpWidget(const SizedBox.shrink());

      expect(() => state.own(0.lx), throwsStateError);
    });

    testWidgets('throws ArgumentError for a resource no adapter can release',
        (tester) async {
      late _OwnerState state;
      await tester.pumpWidget(_Owner(onInit: (s) => state = s));

      expect(() => state.own(Object()), throwsArgumentError);
      expect(state.own(Object(), dispose: (_) {}), isA<Object>());
    });

    testWidgets(
        'reports a cleanup failure and still releases the rest and calls super',
        (tester) async {
      late _OwnerState state;
      late LxVar<int> survivor;
      await tester.pumpWidget(
        _Owner(
          onInit: (s) {
            state = s;
            survivor = s.own(1.lx);
            s.own(() => throw StateError('cleanup failed'));
          },
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(tester.takeException(), isStateError);
      expect(survivor.isDisposed, isTrue);
      expect(state.superDisposed, isTrue);
    });
  });
}
