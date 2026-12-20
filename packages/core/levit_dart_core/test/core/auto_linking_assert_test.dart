import 'dart:async';
import 'package:test/test.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';

class _PendingController extends LevitController {
  final release = Completer<void>();
  late final LxInt owned;

  @override
  Future<void> onInit() async {
    super.onInit();
    await release.future;
    owned = 1.lx;
  }
}

class _FactoryController extends LevitController {
  final owned = 1.lx;
}

void main() {
  setUp(() {
    Levit.enableAutoLinking();
  });

  tearDown(() async {
    await Levit.reset(force: true);
    Levit.disableAutoLinking();
  });

  group('Auto-linking diagnostics for missing capture contexts', () {
    for (final factory in [false, true]) {
      final operation = factory ? 'an async factory' : 'async onInit';
      test('unrelated reactives stay independent and silent during $operation',
          () async {
        final scope = Levit.createScope('capture');
        final logs = <String>[];
        late final LxInt owned;
        late final LxInt outside;
        void createOutside(Completer<void> release) {
          try {
            outside = runZoned(
              () => 0.lx,
              zoneSpecification: ZoneSpecification(
                print: (_, __, ___, line) => logs.add(line),
              ),
            );
            addTearDown(outside.close);
          } finally {
            release.complete();
          }
        }

        try {
          if (factory) {
            final started = Completer<void>();
            final release = Completer<void>();
            scope.lazyPutAsync(() async {
              started.complete();
              await release.future;
              return _FactoryController();
            }, isFactory: true);
            final pending = scope.findAsync<_FactoryController>();
            await started.future;
            createOutside(release);
            owned = (await pending).owned;
          } else {
            final controller = scope.put(_PendingController.new);
            createOutside(controller.release);
            await scope.waitForInitialization();
            owned = controller.owned;
          }
        } finally {
          await scope.dispose();
        }

        expect(owned.isDisposed, isTrue);
        expect(outside.ownerId, isNull);
        expect(outside.isDisposed, isFalse);
        expect(logs, isEmpty);
      });
    }

    test(
      'prints warning when reactive created in active scope but without capture list in zone',
      () {
        // Capture printed output
        final printLogs = <String>[];
        final spec = ZoneSpecification(
          print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
            printLogs.add(line);
          },
        );

        runZoned(() {
          LevitAutoLinkSpi.runCaptured(() {
            // Now we are inside a capture scope (_activeCaptureScopes > 0)
            // But we need to erase the captureKey from the Zone.
            final erasedZone = Zone.current.fork(
              zoneValues: {
                // Overwrite the capture list with null
                LevitAutoLinkSpi.captureKey: null,
              },
            );

            erasedZone.run(() {
              // Creating an LxInt here should trigger the specific assert.
              0.lx.named('ErasedTestVar');
            });
          });
        }, zoneSpecification: spec);

        expect(
          printLogs.any(
            (line) => line.contains(
              'created inside an active capture scope but no capture list',
            ),
          ),
          isTrue,
          reason: 'Should have printed the missing capture list warning.',
        );
      },
    );

    test(
      'warning path still assigns owner from listener context when capture list is missing',
      () {
        final printLogs = <String>[];
        final spec = ZoneSpecification(
          print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
            printLogs.add(line);
          },
        );

        runZoned(() {
          LxSpi.runWithOwner('context-owner', () {
            LevitAutoLinkSpi.runCaptured(() {
              final erasedZone = Zone.current.fork(
                zoneValues: {LevitAutoLinkSpi.captureKey: null},
              );

              erasedZone.run(() {
                final reactive = 0.lx.named('ContextOwnerVar');
                expect(reactive.ownerId, 'context-owner');
              });
            });
          });
        }, zoneSpecification: spec);

        expect(
          printLogs.any(
            (line) => line.contains(
              'created inside an active capture scope but no capture list',
            ),
          ),
          isTrue,
        );
      },
    );
  });
}
