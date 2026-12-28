import 'package:levit_devtools/levit_devtools.dart';
import 'package:levit_devtools/src/vm_service_transport.dart'
    show attachForBuildMode;
import 'package:levit_monitor/levit_monitor.dart';
import 'package:test/test.dart';

class _ClosableTransport extends LevitTransport {
  _ClosableTransport({this.throwOnClose = false});
  final bool throwOnClose;
  bool closed = false;

  @override
  void send(LevitMonitorEvent event) {}

  @override
  Future<void> close() async {
    closed = true;
    if (throwOnClose) throw StateError('close-failed');
  }
}

void main() {
  tearDown(LevitDevTools.detach);

  test(
    'release mode closes eagerly supplied extraTransports and skips extraTransportsBuilder',
    () async {
      final first = _ClosableTransport(throwOnClose: true);
      final second = _ClosableTransport();
      var builderCalled = false;

      await attachForBuildMode(
        isProduct: true,
        extraTransports: [first, second],
        extraTransportsBuilder: () {
          builderCalled = true;
          return [_ClosableTransport()];
        },
      );

      expect(builderCalled, isFalse);
      expect(first.closed, isTrue);
      expect(second.closed, isTrue);
      expect((await LevitDevTools.status()).monitoring, isFalse);
    },
  );

  test(
    'non-release mode invokes extraTransportsBuilder and closes built transports on detach',
    () async {
      final built = _ClosableTransport();
      var builderCalled = false;

      await attachForBuildMode(
        isProduct: false,
        extraTransportsBuilder: () {
          builderCalled = true;
          return [built];
        },
      );

      expect(builderCalled, isTrue);
      expect(built.closed, isFalse);
      expect((await LevitDevTools.status()).monitoring, isTrue);

      await LevitDevTools.detach();
      expect(built.closed, isTrue);
    },
  );

  test(
    'attach closes transports from extraTransportsBuilder if LevitMonitor.attach fails',
    () async {
      final first = _ClosableTransport(throwOnClose: true);
      final second = _ClosableTransport();

      await expectLater(
        attachForBuildMode(
          isProduct: false,
          maxPendingEvents: 0,
          extraTransportsBuilder: () => [first, second],
        ),
        throwsRangeError,
      );

      expect(first.closed, isTrue);
      expect(second.closed, isTrue);
    },
  );
}
