import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

void main() {
  for (final sensitive in [true, false]) {
    test(
        'derived streams and reductions inherit source sensitivity of $sensitive',
        () async {
      final source = LxStream(Stream.value(7), isSensitive: sensitive);
      final value = LxVar(7, isSensitive: sensitive);
      final computed = LxComputed(() => value.value, isSensitive: sensitive);
      final reduced = source.reduce((a, b) => a + b);
      final folded = source.fold(0, (a, b) => a + b);
      final outputs = <LxReactive>[
        source.map((v) => v),
        source.asyncMap((v) async => v),
        source.expand((v) => [v]),
        source.where((_) => true),
        source.distinct(),
        source.transform((stream) => stream),
        value.transform((stream) => stream),
        computed.transform((stream) => stream),
        reduced,
        folded,
        reduced.asLxStream,
      ];
      expect(await reduced.wait, 7);
      expect(await folded.wait, 7);
      for (final output in outputs.reversed) {
        expect(output.isSensitive, sensitive);
        await output.close();
      }
      await computed.close();
      await value.close();
      await source.close();
    });
  }
}
