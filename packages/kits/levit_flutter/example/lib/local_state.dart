// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

/// Run with `flutter run -t lib/local_state.dart` from this example package.
///
/// Ephemeral UI state without a scope or a controller:
/// - [HoverCard] keeps hover and tap state inline with `LStateBuilder`.
/// - [Spinner] is an ordinary `StatefulWidget` that keeps Flutter's ticker and
///   lifecycle, and adds Levit ownership with `LevitStateMixin`.
void main() {
  runApp(const LocalStateApp());
}

class LocalStateApp extends StatelessWidget {
  const LocalStateApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Local widget state')),
          body: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoverCard(label: 'Hover or tap me'),
                SizedBox(height: 32),
                Spinner(),
              ],
            ),
          ),
        ),
      );
}

/// Inline local state: `create` runs once per mount, and every reactive it
/// creates is closed when the card unmounts.
class HoverCard extends StatelessWidget {
  const HoverCard({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => LStateBuilder(
        create: () => (hovered: false.lx, taps: 0.lx),
        builder: (context, s) => MouseRegion(
          onEnter: (_) => s.hovered.value = true,
          onExit: (_) => s.hovered.value = false,
          child: GestureDetector(
            onTap: () => s.taps.value++,
            child: Card(
              elevation: s.hovered() ? 8 : 1,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('$label (${s.taps()} taps)'),
              ),
            ),
          ),
        ),
      );
}

/// Flutter owns the ticker and lifecycle; Levit owns the resources.
class Spinner extends StatefulWidget {
  const Spinner({super.key});

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  late final spin = own(
    AnimationController(vsync: this, duration: const Duration(seconds: 2)),
  );
  late final paused = own(false.lx);
  late final label = lxComputed(() => paused() ? 'Resume' : 'Pause');

  @override
  void initState() {
    super.initState();
    spin.repeat();
  }

  void _toggle() {
    paused.value = !paused.value;
    paused.value ? spin.stop() : spin.repeat();
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotationTransition(
            turns: spin,
            child: const Icon(Icons.refresh, size: 48),
          ),
          LWatch(
            () => TextButton(onPressed: _toggle, child: Text(label())),
          ),
        ],
      );
}
