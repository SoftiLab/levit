import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../harness/benchmark.dart';
import 'dashboard_theme.dart';
import 'sample_scale.dart';
import 'timings.dart';

/// One track per implementation with a tick for every measured sample, so the
/// spread behind each median stays visible.
class SamplePlot extends StatelessWidget {
  const SamplePlot(this.timings, {super.key, required this.narrow});

  final List<Timings> timings;

  /// Places names above their tracks instead of beside them.
  final bool narrow;

  static const _nameWidth = 150.0;
  static const _valueWidth = 76.0;

  @override
  Widget build(BuildContext context) {
    final colors = SheetColors.of(context);
    final text = Theme.of(context).textTheme;
    final scale = SampleScale(timings.expand((timing) => timing.samples));
    final value = text.titleSmall!.copyWith(fontFeatures: tabularFigures);
    return Column(
      children: [
        for (final timing in timings)
          Tooltip(
            message:
                '${timing.result.displayLabel}: median '
                '${formatMicros(timing.median)}, p95 '
                '${formatMicros(timing.p95)}, range '
                '${formatMicros(timing.min)} to ${formatMicros(timing.max)}',
            child: Builder(
              builder: (context) {
                final track = CustomPaint(
                  size: Size.infinite,
                  painter: _TrackPainter(timing, scale, colors),
                );
                final name = Text(
                  timing.result.displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium,
                );
                final median = Text(formatMicros(timing.median), style: value);
                return narrow
                    ? Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: name),
                              median,
                            ],
                          ),
                          SizedBox(height: 30, child: track),
                        ],
                      )
                    : SizedBox(
                        height: 34,
                        child: Row(
                          children: [
                            SizedBox(width: _nameWidth, child: name),
                            Expanded(child: track),
                            SizedBox(
                              width: _valueWidth,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: median,
                              ),
                            ),
                          ],
                        ),
                      );
              },
            ),
          ),
        Padding(
          padding: narrow
              ? EdgeInsets.zero
              : const EdgeInsets.only(left: _nameWidth, right: _valueWidth),
          child: SizedBox(
            height: 20,
            width: double.infinity,
            child: CustomPaint(
              painter: _AxisPainter(
                scale,
                text.labelSmall,
                MediaQuery.textScalerOf(context),
              ),
            ),
          ),
        ),
        if (scale.isLog)
          Align(
            alignment: Alignment.centerRight,
            child: Text('Log scale', style: text.labelSmall),
          ),
      ],
    );
  }
}

/// Centers each label under its tick, keeps the end labels inside the plot, and
/// drops inner labels that would touch a neighbor.
class _AxisPainter extends CustomPainter {
  _AxisPainter(this.scale, this.style, this.textScaler);

  final SampleScale scale;
  final TextStyle? style;
  final TextScaler textScaler;

  static const _gap = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final labels = [
      for (final tick in scale.ticks)
        TextPainter(
          text: TextSpan(text: _label(tick), style: style),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout(),
    ];
    final lastLeft = size.width - labels.last.width;
    var right = double.negativeInfinity;
    for (final (index, label) in labels.indexed) {
      final isLast = index == labels.length - 1;
      final center = scale.position(scale.ticks[index]) * size.width;
      final left = isLast ? lastLeft : math.max(0.0, center - label.width / 2);
      final fits =
          left >= right + _gap && left + label.width + _gap <= lastLeft;
      if (isLast || fits) {
        label.paint(canvas, Offset(left, 4));
        right = left + label.width;
      }
      label.dispose();
    }
  }

  static String _label(double micros) {
    final (value, unit) = micros < 1000
        ? (micros, 'µs')
        : micros < 1000000
        ? (micros / 1000, 'ms')
        : (micros / 1000000, 's');
    final digits = value.toStringAsFixed(2);
    return '${digits.replaceFirst(RegExp(r'\.?0+$'), '')} $unit';
  }

  @override
  bool shouldRepaint(_AxisPainter oldDelegate) =>
      oldDelegate.scale != scale ||
      oldDelegate.style != style ||
      oldDelegate.textScaler != textScaler;
}

class _TrackPainter extends CustomPainter {
  _TrackPainter(this.timing, this.scale, this.colors);

  final Timings timing;
  final SampleScale scale;
  final SheetColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    double x(num micros) => scale.position(micros) * size.width;
    final middle = size.height / 2;

    final grid = Paint()
      ..color = colors.line
      ..strokeWidth = 1;
    for (final tick in scale.ticks) {
      canvas.drawLine(Offset(x(tick), 0), Offset(x(tick), size.height), grid);
    }

    final mark = timing.result.framework == Framework.levit
        ? colors.levit
        : colors.mark;
    canvas.drawLine(
      Offset(x(timing.min), middle),
      Offset(x(timing.max), middle),
      Paint()
        ..color = mark.withValues(alpha: 0.4)
        ..strokeWidth = 1,
    );
    final sample = Paint()
      ..color = mark.withValues(alpha: 0.4)
      ..strokeWidth = 1.5;
    for (final micros in timing.samples) {
      canvas.drawLine(
        Offset(x(micros), middle - 6),
        Offset(x(micros), middle + 6),
        sample,
      );
    }

    final median = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x(timing.median), middle),
        width: 4,
        height: 22,
      ),
      const Radius.circular(2),
    );
    canvas.drawRRect(median.inflate(2), Paint()..color = colors.plane);
    canvas.drawRRect(median, Paint()..color = mark);
  }

  @override
  bool shouldRepaint(_TrackPainter oldDelegate) =>
      oldDelegate.timing != timing ||
      oldDelegate.scale != scale ||
      oldDelegate.colors != colors;
}
