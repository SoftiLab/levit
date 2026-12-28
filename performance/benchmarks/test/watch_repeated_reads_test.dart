import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  for (final width in [4, 1024]) {
    for (final passes in [1, 2]) {
      testWidgets(
        'reading $width inputs ${passes == 1 ? 'once' : 'twice'} rebuilds once per update',
        (tester) async {
          final inputs = List.generate(width, (i) => i.lx);
          var builds = 0;
          var observed = 0;
          await tester.pumpWidget(
            LWatch(() {
              builds++;
              var sum = 0;
              for (var pass = 0; pass < passes; pass++) {
                for (final input in inputs) {
                  sum += input.value;
                }
              }
              observed = sum;
              return const SizedBox.shrink();
            }),
          );

          const updates = 70;
          final samples = <int>[];
          for (var block = 0; block < 9; block++) {
            final before = builds;
            final timer = Stopwatch()..start();
            for (var i = 0; i < updates; i++) {
              inputs.first.value++;
              await tester.pump();
            }
            timer.stop();
            expect(builds - before, updates);
            expect(
              observed,
              (width * (width - 1) ~/ 2 + inputs.first.value) * passes,
            );
            if (block >= 2) samples.add(timer.elapsedMicroseconds);
          }
          samples.sort();
          final median = samples[samples.length ~/ 2] / updates;
          debugPrint(
            'LWatch $width x $passes ${median.toStringAsFixed(1)} us/pump',
          );

          await tester.pumpWidget(const SizedBox.shrink());
          for (final input in inputs) {
            expect(input.hasListener, isFalse);
            await input.dispose();
          }
        },
      );
    }
  }
}
