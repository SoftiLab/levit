import 'package:material_ui/material_ui.dart';

/// The surface that UI workloads render on while their frames are measured.
///
/// Its theme is fixed so that the device's light or dark setting never changes
/// the measured work, and nothing beside the workload can schedule a frame.
class MeasurementStage extends StatelessWidget {
  const MeasurementStage({super.key, required this.workload});

  final WidgetBuilder workload;

  static final _theme = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
  );

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _theme,
      child: Material(
        color: Colors.white,
        child: SafeArea(
          top: false,
          child: SizedBox.expand(child: Builder(builder: workload)),
        ),
      ),
    );
  }
}
