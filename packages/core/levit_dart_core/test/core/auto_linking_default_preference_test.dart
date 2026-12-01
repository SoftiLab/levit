import 'package:levit_dart_core/levit_testing.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:test/test.dart';

class _AutoLinkedController extends LevitController {
  final count = 0.lx;
}

void main() {
  tearDown(() async {
    Levit.enableAutoLinking();
    await Levit.reset(force: true);
  });

  group('Default auto-linking preference', () {
    test(
      'is enabled by default unless explicitly disabled by user',
      () {
        Levit.disableAutoLinking();
        expect(Levit.isAutoLinkingEnabled, isFalse);

        // Explicit opt-out prevents default initialization from re-enabling.
        LevitAutoLinkSpi.ensureDefaultAutoLinking();
        expect(Levit.isAutoLinkingEnabled, isFalse);

        // Clearing the opt-out allows default initialization to enable again.
        LevitAutoLinkSpi.resetAutoLinkingPreference();
        LevitAutoLinkSpi.ensureDefaultAutoLinking();
        expect(Levit.isAutoLinkingEnabled, isTrue);
      },
    );

    test(
      'auto-links pure Dart controllers and stores without enableAutoLinking',
      () async {
        Levit.disableAutoLinking();
        LevitAutoLinkSpi.resetAutoLinkingPreference();

        final scope = Levit.createScope('pure_dart_default');
        final controller = scope.put(_AutoLinkedController.new);
        expect(Levit.isAutoLinkingEnabled, isTrue);
        expect(controller.count.isDisposed, isFalse);

        await scope.dispose();
        expect(controller.count.isDisposed, isTrue);

        // Also works inside LevitTestScope without manual bootstrap.
        Levit.disableAutoLinking();
        LevitAutoLinkSpi.resetAutoLinkingPreference();
        final store = LevitStore((_) => 0.lx);
        final harness = LevitTestScope();
        final value = harness.run(store.find);
        expect(value.isDisposed, isFalse);
        await harness.close();
        expect(value.isDisposed, isTrue);
      },
    );
  });
}
