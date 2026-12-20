import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

void main() {
  testWidgets(
    'LWatch preserves unchanged dependency across 1 <-> N transitions without restarting LxAsyncComputed or single-subscription LxStream',
    (tester) async {
      var fetchCount = 0;
      final showExtra = false.lx;
      final extra = 'email@example.com'.lx;
      final user = LxComputed.async<String>(
        () async {
          fetchCount++;
          return 'Ada';
        },
        emitWaitingOnRecompute: true,
      );

      final singleSubController = StreamController<int>();
      final singleStream = LxStream<int>(singleSubController.stream);
      final readExtraForStream = ValueNotifier<bool>(false);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              LWatch(() {
                return switch (user.value) {
                  LxWaiting() => const Text('loading'),
                  LxSuccess(:final value) => Text(
                      showExtra.value ? '$value (${extra.value})' : value,
                    ),
                  _ => const SizedBox.shrink(),
                };
              }),
              ValueListenableBuilder<bool>(
                valueListenable: readExtraForStream,
                builder: (_, includeExtra, __) => LWatch(() {
                  final status = singleStream.value;
                  final suffix = includeExtra ? extra.value : '';
                  return Text('stream:${status.valueOrNull ?? 'none'}:$suffix');
                }),
              ),
            ],
          ),
        ),
      );

      await tester.pump();
      expect(find.text('Ada'), findsOneWidget);
      expect(fetchCount, 1);

      // 1 -> 2 transition keeps `user` subscribed without re-fetching.
      showExtra.value = true;
      await tester.pump();
      expect(find.text('Ada (email@example.com)'), findsOneWidget);
      expect(fetchCount, 1);

      // 2 -> 1 transition also keeps `user` subscribed without re-fetching.
      showExtra.value = false;
      await tester.pump();
      expect(find.text('Ada'), findsOneWidget);
      expect(fetchCount, 1);

      // Single-subscription LxStream survives 1 -> 2 -> 1 transitions without throwing.
      singleSubController.add(7);
      await tester.pump();
      await tester.pump();
      expect(find.text('stream:7:'), findsOneWidget);

      readExtraForStream.value = true;
      await tester.pump();
      expect(find.text('stream:7:email@example.com'), findsOneWidget);

      readExtraForStream.value = false;
      await tester.pump();
      expect(find.text('stream:7:'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await user.close();
        await singleStream.close();
        await singleSubController.close();
        await showExtra.close();
        await extra.close();
      });
      readExtraForStream.dispose();
    },
  );

  testWidgets(
    'LSelectorBuilder bridges nearest LScope in valueBuilder and closes computed on unmount',
    (tester) async {
      final disposedEvents = <LxReactive>[];
      final mw = _DisposeRecorder(disposedEvents);
      Lx.addMiddleware(mw);
      addTearDown(() => Lx.removeMiddleware(mw));

      final count = 2.lx;
      final show = ValueNotifier<bool>(true);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LScope(
            configure: (s) => s.put<int>(() => 10),
            child: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (_, visible, __) {
                if (!visible) return const SizedBox.shrink();
                return LSelectorBuilder<int>(
                  () => Levit.find<int>() + count.value,
                  (val) => Text('sum:$val'),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('sum:12'), findsOneWidget);

      count.value = 5;
      await tester.pump();
      expect(find.text('sum:15'), findsOneWidget);

      show.value = false;
      await tester.pumpAndSettle();
      expect(disposedEvents.whereType<LxComputed<int>>(), isNotEmpty);

      await count.close();
      show.dispose();
    },
  );

  testWidgets(
    'LView.store propagates builder errors instead of swallowing them',
    (tester) async {
      final brokenStore = LevitStore<int>(
        (_) => throw StateError('store builder failed'),
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LScope(
            child: LView<int>.store(
              brokenStore,
              builder: (_, v) => Text('$v'),
              orElse: (_) => const Text('fallback'),
            ),
          ),
        ),
      );

      final error = tester.takeException();
      expect(error, isA<StateError>());
      expect(error.toString(), contains('store builder failed'));
    },
  );

  testWidgets(
    'LScopedView memoizes factory dependency resolution across parent rebuilds',
    (tester) async {
      var builds = 0;
      final tick = ValueNotifier<int>(0);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<int>(
            valueListenable: tick,
            builder: (_, n, __) => LScopedView<int>(
              configure: (s) => s.lazyPut<int>(() => ++builds, isFactory: true),
              builder: (_, value) => Text('tick:$n val:$value'),
            ),
          ),
        ),
      );

      expect(find.text('tick:0 val:1'), findsOneWidget);
      expect(builds, 1);

      tick.value = 1;
      await tester.pump();
      expect(find.text('tick:1 val:1'), findsOneWidget);
      expect(builds, 1);

      tick.dispose();
    },
  );

  testWidgets(
    'LScopedView re-resolves when args length or elements change',
    (tester) async {
      var builds = 0;
      final args = ValueNotifier<List<Object?>>([1]);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<List<Object?>>(
            valueListenable: args,
            builder: (_, currentArgs, __) => LScopedView<int>(
              args: currentArgs,
              configure: (s) => s.lazyPut<int>(() => ++builds, isFactory: true),
              builder: (_, value) => Text('val:$value'),
            ),
          ),
        ),
      );

      expect(find.text('val:1'), findsOneWidget);

      // Equal args do not re-resolve.
      args.value = [1];
      await tester.pump();
      expect(find.text('val:1'), findsOneWidget);

      // Changed element re-resolves.
      args.value = [2];
      await tester.pumpAndSettle();
      expect(find.text('val:2'), findsOneWidget);

      // Changed length re-resolves.
      args.value = [2, 3];
      await tester.pumpAndSettle();
      expect(find.text('val:3'), findsOneWidget);

      args.dispose();
    },
  );

  testWidgets(
    'LRouteScope defers visibility updates during build when a child listens',
    (tester) async {
      final scopeKey = GlobalKey();
      final inRoute = ValueNotifier<bool>(true);
      LRouteVisibility? latest;

      Widget buildRouteScope() => LRouteScope(
            key: scopeKey,
            child: Builder(
              builder: (context) => LWatch(() {
                latest = LRouteScope.visibilityOf(context)?.value;
                return Text('vis:${latest?.name}');
              }),
            ),
          );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<bool>(
            valueListenable: inRoute,
            builder: (_, inside, __) {
              if (!inside) return buildRouteScope();
              return Navigator(
                onGenerateRoute: (settings) => PageRouteBuilder<void>(
                  settings: settings,
                  pageBuilder: (_, __, ___) => buildRouteScope(),
                ),
              );
            },
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(latest, LRouteVisibility.current);

      // Reparenting LRouteScope outside Navigator changes ModalRoute during build.
      inRoute.value = false;
      await tester.pump();
      await tester.pump();
      expect(latest, LRouteVisibility.inactive);
      expect(tester.takeException(), isNull);
      inRoute.dispose();
    },
  );

  testWidgets(
    'LevitScopeLifecycleController disposes internal notifier on close and ignores post-close listener calls',
    (tester) async {
      final lifecycle = LevitScopeLifecycleController();
      void listener() {}
      lifecycle.addListener(listener);

      await lifecycle.close();
      expect(() => lifecycle.addListener(listener), returnsNormally);
      expect(() => lifecycle.removeListener(listener), returnsNormally);
    },
  );
}

final class _DisposeRecorder extends LevitReactiveMiddleware {
  _DisposeRecorder(this.events);
  final List<LxReactive> events;

  @override
  LevitReactiveOnDispose? get onDispose => (next, reactive) => () {
        events.add(reactive);
        next();
      };
}
