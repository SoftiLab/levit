import 'package:material_ui/material_ui.dart';

/// Colors of the results sheet.
///
/// [levit] only ever marks Levit and [heat] only ever means slower. Controls
/// use ink, so neither meaning is diluted.
class SheetColors extends ThemeExtension<SheetColors> {
  const SheetColors({
    required this.plane,
    required this.sheet,
    required this.ink,
    required this.inkMuted,
    required this.inkOnHeat,
    required this.line,
    required this.mark,
    required this.levit,
    required this.error,
    required this.notice,
    required this.heat,
  });

  static const light = SheetColors(
    plane: Color(0xFFEEF1F3),
    sheet: Color(0xFFFFFFFF),
    ink: Color(0xFF12181C),
    inkMuted: Color(0xFF55626A),
    inkOnHeat: Color(0xFF3C474E),
    line: Color(0xFFD8DEE2),
    mark: Color(0xFF7A848B),
    levit: Color(0xFF1D4FD7),
    error: Color(0xFFB3261E),
    notice: Color(0xFFFFF1C9),
    heat: [
      Color(0x00FFFFFF),
      Color(0xFFFBE9DB),
      Color(0xFFF7D3B8),
      Color(0xFFF0B78F),
      Color(0xFFE79A68),
    ],
  );

  static const dark = SheetColors(
    plane: Color(0xFF0E1113),
    sheet: Color(0xFF171B1E),
    ink: Color(0xFFE9EEF0),
    inkMuted: Color(0xFF9BA7AE),
    inkOnHeat: Color(0xFFCBD3D7),
    line: Color(0xFF2B3237),
    mark: Color(0xFF8D989F),
    levit: Color(0xFF4F86FF),
    error: Color(0xFFFF8A80),
    notice: Color(0xFF3A3212),
    heat: [
      Color(0x00171B1E),
      Color(0xFF2E241C),
      Color(0xFF46301F),
      Color(0xFF633F22),
      Color(0xFF834F26),
    ],
  );

  final Color plane;
  final Color sheet;
  final Color ink;
  final Color inkMuted;
  final Color inkOnHeat;
  final Color line;
  final Color mark;
  final Color levit;
  final Color error;
  final Color notice;
  final List<Color> heat;

  static SheetColors of(BuildContext context) =>
      Theme.of(context).extension<SheetColors>()!;

  @override
  SheetColors copyWith() => this;

  @override
  SheetColors lerp(SheetColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// Digits share one width so that columns of timings align.
const tabularFigures = [FontFeature.tabularFigures()];

ThemeData dashboardTheme(Brightness brightness) {
  final colors = brightness == Brightness.light
      ? SheetColors.light
      : SheetColors.dark;
  final base = ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: colors.ink,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.neutral,
      primary: colors.ink,
      onPrimary: colors.sheet,
      surface: colors.sheet,
      onSurface: colors.ink,
      onSurfaceVariant: colors.inkMuted,
      outlineVariant: colors.line,
      error: colors.error,
    ),
  );
  // Derived from the platform's text theme, which carries its font family.
  TextStyle text(double size, FontWeight weight, [Color? color]) =>
      base.textTheme.bodyMedium!.copyWith(
        fontSize: size,
        fontWeight: weight,
        color: color ?? colors.ink,
        height: 1.35,
        letterSpacing: 0,
      );
  return base.copyWith(
    scaffoldBackgroundColor: colors.sheet,
    splashFactory: NoSplash.splashFactory,
    dividerColor: colors.line,
    popupMenuTheme: PopupMenuThemeData(
      color: colors.sheet,
      surfaceTintColor: Colors.transparent,
    ),
    textTheme: base.textTheme.copyWith(
      titleLarge: text(18, FontWeight.w700),
      titleMedium: text(15, FontWeight.w700),
      titleSmall: text(14, FontWeight.w600),
      bodyMedium: text(14, FontWeight.w400),
      bodySmall: text(12.5, FontWeight.w400, colors.inkMuted),
      labelMedium: text(12.5, FontWeight.w600),
      labelSmall: text(11.5, FontWeight.w400, colors.inkMuted),
    ),
    extensions: [colors],
  );
}
