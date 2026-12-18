import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_example_pocket_player/pocket_player.dart';
import 'package:levit_example_pocket_player/pocket_player_vanilla.dart'
    as vanilla;
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  late PlayerController player;

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      PocketPlayerApp(
        createPlayer: () => player = PlayerController(
          tick: const Duration(milliseconds: 100),
        ),
      ),
    );
    await tester.pump();
  }

  /// Unmounts the app so the controller's periodic clock is cancelled
  /// before the test ends.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  AnimationController artworkSpin(WidgetTester tester) {
    final rotation = tester.widget<RotationTransition>(
      find.descendant(
        of: find.byType(Artwork),
        matching: find.byType(RotationTransition),
      ),
    );
    return rotation.turns as AnimationController;
  }

  tearDown(() => Levit.reset(force: true));

  group('Pocket Player', () {
    for (final useLevit in [true, false]) {
      testWidgets(
          '${useLevit ? 'Levit' : 'Flutter'} ignores a seek across a track change',
          (tester) async {
        late vanilla.PlayerController plain;
        if (useLevit) {
          await pumpApp(tester);
        } else {
          await tester.binding.setSurfaceSize(const Size(500, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(vanilla.PocketPlayerAppVanilla(
            createPlayer: () => plain = vanilla.PlayerController(
              tick: const Duration(milliseconds: 100),
            ),
          ));
        }
        const tick = Duration(milliseconds: 100);
        if (useLevit) {
          player.seek(player.current.value.length - tick);
          player.togglePlay();
        } else {
          plain.seek(plain.current.length - tick);
          plain.togglePlay();
        }
        await tester.pump();
        final seek = find.byKey(const Key('seek'));
        final slider = tester.getRect(seek);
        final gesture =
            await tester.startGesture(slider.centerRight - const Offset(25, 0));
        await gesture.moveBy(const Offset(-2, 0));
        await tester.pump();
        expect(tester.widget<Slider>(seek).value,
            greaterThan(demoTracks[1].length.inMilliseconds));
        await tester.pump(tick);
        expect(tester.takeException(), isNull);
        expect(tester.widget<Slider>(seek).max,
            demoTracks[1].length.inMilliseconds);
        expect(tester.widget<Slider>(seek).value, 0);
        await gesture.up();
        await tester.pump();
        expect(useLevit ? player.position.value : plain.position.value,
            Duration.zero);
        await unmount(tester);
      });
    }

    testWidgets(
        'seek bar previews a drag locally and seeks the player only on release',
        (tester) async {
      await pumpApp(tester);
      expect(player.position.value, Duration.zero);

      final slider = tester.getRect(find.byKey(const Key('seek')));
      final gesture = await tester.startGesture(slider.centerLeft);
      await gesture.moveTo(slider.center);
      await tester.pump();

      // Mid-drag: the label shows the preview, the player has not moved.
      expect(player.position.value, Duration.zero);
      expect(
        tester.widget<Text>(find.byKey(const Key('elapsed'))).data,
        isNot('0:00'),
      );

      await gesture.up();
      await tester.pump();
      expect(player.position.value, greaterThan(Duration.zero));

      await unmount(tester);
    });

    testWidgets('artwork spins only while playing and restarts on a new track',
        (tester) async {
      await pumpApp(tester);
      final spin = artworkSpin(tester);
      expect(spin.isAnimating, isFalse);

      await tester.tap(find.byKey(const Key('play')));
      await tester.pump(); // First frame starts the ticker clock.
      await tester.pump(const Duration(seconds: 1));
      expect(spin.isAnimating, isTrue);
      expect(spin.value, greaterThan(0.1));

      await tester.tap(find.byTooltip('Next'));
      await tester.pump();
      // Same State, new track: didUpdateWidget reset the turn and kept going.
      expect(artworkSpin(tester), same(spin));
      expect(spin.value, lessThan(0.05));
      expect(spin.isAnimating, isTrue);

      await tester.tap(find.byKey(const Key('play')));
      await tester.pump();
      expect(spin.isAnimating, isFalse);

      await unmount(tester);
    });

    testWidgets('queue tab keeps its filter across tab switches',
        (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('filter')), 'harbor');
      await tester.pump();
      expect(find.text('Paper Lanterns'), findsOneWidget);
      expect(find.text('Slow Orbit'), findsNothing);

      await tester.tap(find.text('Now Playing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byKey(const Key('filter')));
      expect(field.controller!.text, 'harbor');
      expect(find.text('Slow Orbit'), findsNothing);
      expect(find.text('Low Tides'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('an expanded track tile stays expanded when the filter changes',
        (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('more-tides')));
      await tester.pump();
      expect(find.byKey(const ValueKey('details-tides')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('filter')), 'tides');
      await tester.pump();
      expect(find.byKey(const ValueKey('details-tides')), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('closing the player releases the controller and its clock',
        (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byKey(const Key('play')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(player.position.value, const Duration(milliseconds: 300));

      await unmount(tester);

      expect(player.isClosed, isTrue);
      expect(player.position.isDisposed, isTrue);
    });
  });
}
