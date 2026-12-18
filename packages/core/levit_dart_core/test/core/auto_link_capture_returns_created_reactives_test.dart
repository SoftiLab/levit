import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_dart_core/spi.dart';
import 'package:test/test.dart';

class _Owner extends LevitController {}

void main() {
  setUp(Levit.enableAutoLinking);

  tearDown(() async {
    Levit.enableAutoLinking();
    await Levit.reset(force: true);
  });

  group('LevitAutoLinkSpi.runCapturing', () {
    test('explicit ownership survives a failed local build', () async {
      final scope = Levit.createScope('parent');
      addTearDown(scope.dispose);
      final owner = scope.put<_Owner>(_Owner.new);
      final existing = owner.own(1.lx);
      late LxVar<int> claimed;
      late LxVar<int> local;
      expect(
        () => LevitAutoLinkSpi.runCapturing<void>(() {
          expect(LevitAutoLinkSpi.releaseFromCapture(existing), isFalse);
          local = 1.lx;
          claimed = owner.own(1.lx);
          throw StateError('create failed');
        }, ownerId: 'child'),
        throwsStateError,
      );
      await pumpEventQueue();
      expect(local.isDisposed, isTrue);
      expect(claimed.ownerId, owner.ownerPath);
      expect(claimed.isDisposed, isFalse);
      await scope.dispose();
      expect(claimed.isDisposed, isTrue);
    });

    test('returns the result and every reactive created, in creation order',
        () {
      final (result, captured) = LevitAutoLinkSpi.runCapturing(
        () => (flag: false.lx, count: 0.lx),
      );

      expect(captured, [same(result.flag), same(result.count)]);
      expect(result.flag.isDisposed, isFalse);
      expect(result.count.isDisposed, isFalse);
    });

    test('assigns ownerId to captured reactives without an owner', () {
      final (named, captured) = LevitAutoLinkSpi.runCapturing(
        () => 0.lx,
        ownerId: 'Widget#1',
      );

      expect(captured.single, same(named));
      expect(named.ownerId, 'Widget#1');
    });

    test('returns an empty list when auto-linking is disabled', () {
      Levit.disableAutoLinking();

      final (result, captured) = LevitAutoLinkSpi.runCapturing(() => 0.lx);

      expect(captured, isEmpty);
      expect(result.isDisposed, isFalse);
    });

    test('closes already-created reactives when the builder throws', () async {
      late LxVar<int> created;

      expect(
        () => LevitAutoLinkSpi.runCapturing<void>(() {
          created = 0.lx;
          throw StateError('boom');
        }),
        throwsStateError,
      );

      await pumpEventQueue();
      expect(created.isDisposed, isTrue);
    });

    test('rejects asynchronous builders and closes what they created',
        () async {
      late LxVar<int> created;

      expect(
        () => LevitAutoLinkSpi.runCapturing(() async {
          created = 0.lx;
        }),
        throwsArgumentError,
      );

      await pumpEventQueue();
      expect(created.isDisposed, isTrue);
    });
  });
}
