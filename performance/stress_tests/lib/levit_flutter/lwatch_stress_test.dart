import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

import 'paired_timing.dart';

void main() {
  setUp(() async {
    await Levit.reset(force: true);
  });

  group('Stress Test: LWatch', () {
    testWidgets('Fan-In - LWatch observing 5000 sources', (tester) async {
      print('[Description] Tests LWatch with many dependencies.');
      const sourceCount = 5000;
      const updates = 40;
      final sources = List.generate(sourceCount, (_) => 0.lx);
      final notifiers = List.generate(sourceCount, (_) => ValueNotifier(0));
      var tick = 0;

      final timing = await timePaired(
        cycles: updates,
        chunks: 4,
        warmup: 5,
        beforeLevit: () => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(() {
              var sum = 0;
              for (final s in sources) {
                sum += s.value;
              }
              return Text('Sum: $sum');
            }),
          ),
        ),
        levit: () {
          sources[1].value = ++tick;
          return tester.pump();
        },
        beforeBaseline: () => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ListenableBuilder(
              listenable: Listenable.merge(notifiers),
              builder: (context, _) {
                var sum = 0;
                for (final n in notifiers) {
                  sum += n.value;
                }
                return Text('Sum: $sum');
              },
            ),
          ),
        ),
        baseline: () {
          notifiers[1].value = ++tick;
          return tester.pump();
        },
      );

      print(
        'LWatch Fan-In: $sourceCount sources, $updates single-source update rebuilds in ${timing.levit.inMilliseconds}ms',
      );
      print(
        'Baseline ListenableBuilder Fan-In: $sourceCount sources, $updates single-source update rebuilds in ${timing.baseline.inMilliseconds}ms',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      for (final s in sources) {
        s.dispose();
      }
      for (final n in notifiers) {
        n.dispose();
      }
    });

    testWidgets('Rapid Rebuild - 60fps simulation for 2 seconds', (
      tester,
    ) async {
      print(
        '[Description] Simulates 60fps updates and measures rebuild performance.',
      );
      final source = 0.lx;
      final notifier = ValueNotifier(0);
      const frames = 1200; // 20 seconds at 60fps
      const frameDuration = Duration(milliseconds: 16);
      var levitBuilds = 0;
      var baselineBuilds = 0;
      var tick = 0;

      final timing = await timePaired(
        cycles: frames,
        beforeLevit: () => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch(() {
              levitBuilds++;
              return Text('Value: ${source.value}');
            }),
          ),
        ),
        levit: () {
          source.value = ++tick;
          return tester.pump(frameDuration);
        },
        beforeBaseline: () => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableBuilder<int>(
              valueListenable: notifier,
              builder: (context, value, _) {
                baselineBuilds++;
                return Text('Value: $value');
              },
            ),
          ),
        ),
        baseline: () {
          notifier.value = ++tick;
          return tester.pump(frameDuration);
        },
      );

      print(
        'Rapid Rebuild: $frames frame updates in ${timing.levit.inMilliseconds}ms',
      );
      print(
        'Baseline ValueListenableBuilder: $frames frame updates in ${timing.baseline.inMilliseconds}ms',
      );
      expect(levitBuilds, greaterThanOrEqualTo(frames));
      expect(baselineBuilds, greaterThanOrEqualTo(frames));

      await tester.pumpWidget(const SizedBox.shrink());
      source.dispose();
      notifier.dispose();
    });

    testWidgets('Subscribe Cleanup - 5000 mount/unmount cycles', (
      tester,
    ) async {
      print('[Description] Verifies LWatch cleans up subscriptions correctly.');
      final source = 0.lx;
      final notifier = ValueNotifier(0);
      const cycles = 5000;

      final timing = await timePaired(
        cycles: cycles,
        levit: () async {
          await tester.pumpWidget(
            Directionality(
                textDirection: TextDirection.ltr,
                child: LWatch(() => Text('Value: ${source.value}'))),
          );
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: SizedBox.shrink()));
        },
        baseline: () async {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: ValueListenableBuilder<int>(
                valueListenable: notifier,
                builder: (context, value, _) => Text('Value: $value'),
              ),
            ),
          );
          await tester.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr, child: SizedBox.shrink()));
        },
      );

      expect(source.hasListener, isFalse);
      print(
        'LWatch Subscribe Cleanup: $cycles mount/unmount cycles in ${timing.levit.inMilliseconds}ms',
      );
      print(
        'Baseline ValueListenableBuilder: $cycles mount/unmount cycles in ${timing.baseline.inMilliseconds}ms',
      );

      source.dispose();
      notifier.dispose();
    });
  });
}
