import 'package:material_ui/material_ui.dart';

import 'dashboard_theme.dart';

/// The checkbox mark used by row and column headers. The surrounding header
/// handles taps and semantics so that its whole area is the target.
class SelectBox extends StatelessWidget {
  const SelectBox(this.value, {super.key});

  /// Null when only part of a group is selected.
  final bool? value;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final filled = value != false;
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: filled ? colors.ink : null,
        border: Border.all(
          color: filled ? colors.ink : colors.mark,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: filled
          ? Icon(
              value == null ? Icons.remove_rounded : Icons.check_rounded,
              size: 15,
              color: colors.sheet,
            )
          : null,
    );
  }
}
