import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';
import 'package:levit_dart_core/spi.dart';

class _GreetingController extends LevitController {
  final greeting = 'hello'.lx;
  late final label = lxComputed(() => '${greeting()}!');
}

Widget _app(Widget child) =>
    Directionality(textDirection: TextDirection.ltr, child: child);

void main() {
  setUp(() {
    // Start each test before any scope or controller has activated linking.
    Levit.disableAutoLinking();
    LevitAutoLinkSpi.resetAutoLinkingPreference();
  });
  tearDown(() async {
    Levit.enableAutoLinking();
    await Levit.reset(force: true);
  });

  group('LStateBuilder local state', () {
    testWidgets('a standalone builder closes its first local allocation',
        (tester) async {
      late LxVar<int> local;
      await tester.pumpWidget(LStateBuilder(
        create: () => local = 0.lx,
        builder: (_, __) => const SizedBox.shrink(),
      ));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(local.isDisposed, isTrue);
    });

    testWidgets('first access to a lazy field leaves cleanup to its controller',
        (tester) async {
      final lifecycle = LevitScopeLifecycleController();
      late _GreetingController owner;
      Widget page(Widget child) => LScope(
            lifecycle: lifecycle,
            configure: (scope) => scope.put<_GreetingController>(
              () => owner = _GreetingController(),
            ),
            child: child,
          );
      await tester.pumpWidget(page(LStateBuilder(
        create: () => (label: owner.label, local: 0.lx),
        builder: (_, state) => _app(Text(state.label())),
      )));
      expect(find.text('hello!'), findsOneWidget);
      await tester.pumpWidget(page(const SizedBox.shrink()));
      await tester.pump();
      expect(owner.isClosed, isFalse);
      expect(owner.label.isDisposed, isFalse);
      expect(owner.label.ownerId, owner.ownerPath);
      owner.greeting.value = 'welcome';
      expect(owner.label(), 'welcome!');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await lifecycle.close();
      expect(owner.label.isDisposed, isTrue);
    });

    testWidgets('runs create once across parent rebuilds', (tester) async {
      var creates = 0;
      final parentTick = ValueNotifier(0);
      addTearDown(parentTick.dispose);

      await tester.pumpWidget(
        _app(
          ValueListenableBuilder<int>(
            valueListenable: parentTick,
            builder: (_, tick, __) => LStateBuilder(
              create: () {
                creates++;
                return 0.lx;
              },
              builder: (_, count) => Text('$tick:${count()}'),
            ),
          ),
        ),
      );

      parentTick.value++;
      await tester.pump();
      parentTick.value++;
      await tester.pump();

      expect(creates, 1);
      expect(find.text('2:0'), findsOneWidget);
    });

    testWidgets('rebuilds the builder when owned state is written',
        (tester) async {
      late LxVar<int> count;

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () => 0.lx,
            builder: (_, c) {
              count = c;
              return Text('count ${c()}');
            },
          ),
        ),
      );

      count.value = 3;
      await tester.pump();

      expect(find.text('count 3'), findsOneWidget);
    });

    testWidgets('closes every reactive created in a record on unmount',
        (tester) async {
      late ({
        LxVar<bool> hovered,
        LxVar<int> taps,
        LxComputed<String> label
      }) state;

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () {
              final hovered = false.lx;
              final taps = 0.lx;
              return (
                hovered: hovered,
                taps: taps,
                label: LxComputed(() => '${hovered()}:${taps()}'),
              );
            },
            builder: (_, s) {
              state = s;
              return Text(s.label());
            },
          ),
        ),
      );

      expect(state.hovered.isDisposed, isFalse);

      await tester.pumpWidget(_app(const SizedBox.shrink()));
      await tester.pump();

      expect(state.hovered.isDisposed, isTrue);
      expect(state.taps.isDisposed, isTrue);
      expect(state.label.isDisposed, isTrue);
    });

    testWidgets('runs dispose before the captured reactives close',
        (tester) async {
      final events = <String>[];
      late LxVar<int> count;

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () => 0.lx,
            dispose: (c) {
              count = c;
              events.add('dispose:closed=${c.isDisposed}');
            },
            builder: (_, c) => Text('${c()}'),
          ),
        ),
      );

      await tester.pumpWidget(_app(const SizedBox.shrink()));
      await tester.pump();

      expect(events, ['dispose:closed=false']);
      expect(count.isDisposed, isTrue);
    });

    testWidgets('recreates state when the key changes', (tester) async {
      final created = <LxVar<int>>[];

      Widget build(String key) => _app(
            LStateBuilder(
              key: ValueKey(key),
              create: () {
                final count = 0.lx;
                created.add(count);
                return count;
              },
              builder: (_, c) => Text('${c()}'),
            ),
          );

      await tester.pumpWidget(build('a'));
      created.single.value = 5;
      await tester.pumpWidget(build('b'));
      await tester.pump();

      expect(created, hasLength(2));
      expect(created.first.isDisposed, isTrue);
      expect(find.text('0'), findsOneWidget);
    });

    testWidgets('create resolves controllers from the enclosing LScope',
        (tester) async {
      await tester.pumpWidget(
        _app(
          LScope(
            configure: (scope) => scope.put<_GreetingController>(
              _GreetingController.new,
            ),
            child: LStateBuilder(
              create: () => Levit.find<_GreetingController>().greeting,
              builder: (_, greeting) => Text(greeting()),
            ),
          ),
        ),
      );

      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('leaves borrowed reactives open on unmount', (tester) async {
      final borrowed = 'shared'.lx;
      addTearDown(borrowed.close);

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () => borrowed,
            builder: (_, value) => Text(value()),
          ),
        ),
      );

      await tester.pumpWidget(_app(const SizedBox.shrink()));
      await tester.pump();

      expect(borrowed.isDisposed, isFalse);
    });

    testWidgets('leaves ownership to dispose when auto-linking is disabled',
        (tester) async {
      Levit.disableAutoLinking();
      late LxVar<int> count;

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () => 0.lx,
            dispose: (c) => c.close(),
            builder: (_, c) {
              count = c;
              return Text('${c()}');
            },
          ),
        ),
      );

      await tester.pumpWidget(_app(const SizedBox.shrink()));
      await tester.pump();

      expect(count.isDisposed, isTrue);
    });

    testWidgets('reports a failing dispose callback and still closes state',
        (tester) async {
      late LxVar<int> count;

      await tester.pumpWidget(
        _app(
          LStateBuilder(
            create: () => 0.lx,
            dispose: (_) => throw StateError('dispose failed'),
            builder: (_, c) {
              count = c;
              return Text('${c()}');
            },
          ),
        ),
      );

      await tester.pumpWidget(_app(const SizedBox.shrink()));
      await tester.pump();

      expect(tester.takeException(), isStateError);
      expect(count.isDisposed, isTrue);
    });

    testWidgets('reports delayed dispose errors without delaying local cleanup',
        (tester) async {
      final failure = StateError('delayed cleanup');
      late LxVar<int> local;
      final reported = <FlutterErrorDetails>[];
      final handler = FlutterError.onError;
      FlutterError.onError = reported.add;
      try {
        await tester.pumpWidget(LStateBuilder(
          create: () => local = 0.lx,
          builder: (_, __) => const SizedBox.shrink(),
          dispose: (_) async {
            await Future<void>.delayed(const Duration(seconds: 1));
            throw failure;
          },
        ));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(local.isDisposed, isTrue);
        expect(reported, isEmpty);
        await tester.pump(const Duration(seconds: 1));
      } finally {
        FlutterError.onError = handler;
      }
      expect(reported.single.exception, same(failure));
      expect(reported.single.library, 'levit_flutter_core');
    });
  });
}
