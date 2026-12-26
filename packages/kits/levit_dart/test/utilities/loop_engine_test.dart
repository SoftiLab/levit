import 'dart:async';
import 'dart:mirrors';

import 'package:levit_dart/levit_dart.dart';
import 'package:levit_dart/src/utilities/isolate_bridge.dart';
import 'package:levit_dart/utilities.dart';
import 'package:test/test.dart';

void _noopBody() {}

class _LoopController extends LevitController with LevitLoopMixin {}

FutureOr<void> _noopBody_1() {}

void _noopLoopBody() {}
void _fastLoopBody() {}

class TestLoopController extends LevitController with LevitLoopMixin {}

InstanceMirror _newLoopExecutor(LibraryMirror lib) {
  final executorSymbol = MirrorSystem.getSymbol('_LoopExecutor', lib);
  final executorClass = lib.declarations[executorSymbol] as ClassMirror;
  final statuses = <LxStatus<dynamic>>[];

  return executorClass.newInstance(const Symbol(''), [
    () {},
    null,
    (LxStatus<dynamic> status) => statuses.add(status),
  ]);
}

void _invokeIsolateCommandHandler(
  LibraryMirror lib,
  dynamic message,
  Object executor,
  StreamSubscription<dynamic> subscription,
  LevitIsolateReceivePort receivePort,
  void Function() exit,
) {
  final serviceSymbol = MirrorSystem.getSymbol('_IsolateLoopService', lib);
  final handlerSymbol = MirrorSystem.getSymbol('_handleCommand', lib);
  final serviceClass = lib.declarations[serviceSymbol] as ClassMirror;
  serviceClass.invoke(handlerSymbol, [
    message,
    executor,
    subscription,
    receivePort,
    exit,
  ]);
}

class _LoopOwner extends LevitController with LevitLoopMixin {}

class _Service implements LevitLoopService {
  @override
  final status = LxVar<LxStatus<dynamic>>(LxIdle());
  int resumes = 0;
  @override
  void start() {}
  @override
  void pause() {}
  @override
  void resume() {
    resumes++;
  }

  @override
  Future<void> stop() => status.dispose();
}

class _TestService implements LevitLoopService {
  @override
  final status = LxVar<LxStatus<dynamic>>(LxIdle());

  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;

  @override
  void pause() => pauseCount++;

  @override
  void resume() => resumeCount++;

  @override
  void start() {}

  @override
  Future<void> stop() async => stopCount++;
}

void main() {
  group('isolate loop cleanup race', () {
    test(
      'isolate loop start/stop can race without leaving stale service state',
      () async {
        final controller = _LoopController();
        controller.onInit();

        controller.loopEngine.startIsolateLoop(
          'iso',
          _noopBody,
          delay: const Duration(milliseconds: 10),
        );
        await controller.loopEngine.stopService('iso');

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(controller.loopEngine.getServiceStatus('iso'), isNull);

        controller.loopEngine.startIsolateLoop(
          'iso',
          _noopBody,
          delay: const Duration(milliseconds: 10),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(controller.loopEngine.getServiceStatus('iso'), isNotNull);

        await controller.loopEngine.stopService('iso');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.loopEngine.getServiceStatus('iso'), isNull);

        await controller.onClose();
      },
    );
  });

  group('isolate loop spawn failure', () {
    test('startIsolateLoop reports LxError when isolate spawn throws',
        () async {
      final engine = LevitLoopEngine();

      final lib = reflectClass(LevitLoopEngine).owner as LibraryMirror;
      final spawnerSymbol = MirrorSystem.getSymbol('_spawnIsolate', lib);
      final originalSpawner = lib.getField(spawnerSymbol).reflectee;

      addTearDown(() {
        lib.setField(spawnerSymbol, originalSpawner);
      });

      lib.setField(spawnerSymbol, (entryPoint, message, {String? debugName}) {
        throw StateError('spawn-fail');
      });

      engine.startIsolateLoop('bad_loop', _noopBody_1);

      LxStatus<dynamic>? status;
      final deadline = DateTime.now().add(const Duration(seconds: 1));
      while (DateTime.now().isBefore(deadline)) {
        status = engine.getServiceStatus('bad_loop')?.value;
        if (status is LxError) break;
        await Future.delayed(const Duration(milliseconds: 10));
      }

      expect(status, isA<LxError>());
      await engine.dispose();
    });
  });

  group('isolate stop while paused', () {
    group('Isolate loop pause, resume, and stop', () {
      test('pause requested immediately keeps isolate loop waiting', () async {
        final controller = TestLoopController();
        controller.onInit();

        controller.loopEngine.startIsolateLoop(
          'paused_before_ready',
          _fastLoopBody,
          delay: const Duration(milliseconds: 10),
        );
        controller.loopEngine.pauseService('paused_before_ready');

        await Future.delayed(const Duration(milliseconds: 150));

        expect(
          controller.loopEngine.getServiceStatus('paused_before_ready')?.value,
          isA<LxWaiting<dynamic>>(),
        );

        await controller.loopEngine.stopService('paused_before_ready');
        await controller.onClose();
      });

      test('stop an isolate loop while it is paused', () async {
        final controller = TestLoopController();
        controller.onInit();

        // Start an isolate loop
        controller.loopEngine.startIsolateLoop(
          'test_loop',
          _noopLoopBody,
          delay: const Duration(milliseconds: 10),
        );

        // Wait for it to start
        await Future.delayed(const Duration(milliseconds: 50));

        // Pause it
        controller.loopEngine.pauseService('test_loop');
        await Future.delayed(const Duration(milliseconds: 20));

        // Stop it while paused (This should hit the cleanup path for pauseCompleter in isolate)
        await controller.loopEngine.stopService('test_loop');

        expect(controller.loopEngine.getServiceStatus('test_loop'), isNull);

        await controller.onClose();
      });

      test('resume an isolate loop after pausing it', () async {
        final controller = TestLoopController();
        controller.onInit();

        controller.loopEngine.startIsolateLoop(
          'resume_loop',
          _noopLoopBody,
          delay: const Duration(milliseconds: 10),
        );

        await Future.delayed(const Duration(milliseconds: 80));
        controller.loopEngine.pauseService('resume_loop');
        await Future.delayed(const Duration(milliseconds: 20));
        controller.loopEngine.resumeService('resume_loop');
        await Future.delayed(const Duration(milliseconds: 80));

        expect(
          controller.loopEngine.getServiceStatus('resume_loop')?.value,
          isNot(isA<LxIdle<dynamic>>()),
        );

        await controller.loopEngine.stopService('resume_loop');
        await controller.onClose();
      });
    });
  });

  group('loop executor stop', () {
    test(
      'stopping a paused loop executor completes the pause completer',
      () async {
        final lib = reflectClass(LevitLoopEngine).owner as LibraryMirror;
        final executorSymbol = MirrorSystem.getSymbol('_LoopExecutor', lib);
        final isPausedSymbol = MirrorSystem.getSymbol('_isPaused', lib);
        final pauseCompleterSymbol = MirrorSystem.getSymbol(
          '_pauseCompleter',
          lib,
        );
        final executorClass = lib.declarations[executorSymbol] as ClassMirror;
        final statuses = <LxStatus<dynamic>>[];

        final executor = executorClass.newInstance(const Symbol(''), [
          () {},
          null,
          (LxStatus<dynamic> status) => statuses.add(status),
        ]);

        executor.setField(isPausedSymbol, true);
        executor.invoke(#start, const []);
        await Future<void>.delayed(Duration.zero);

        final pauseCompleter = executor.getField(pauseCompleterSymbol).reflectee
            as Completer<void>?;
        expect(pauseCompleter, isNotNull);
        expect(pauseCompleter!.isCompleted, isFalse);

        executor.invoke(#stop, const []);
        await Future<void>.delayed(Duration.zero);

        expect(pauseCompleter.isCompleted, isTrue);
        expect(statuses.last, isA<LxIdle<dynamic>>());
      },
    );

    group('isolate command handler', () {
      test('handles pause command', () async {
        final lib = reflectClass(LevitLoopEngine).owner as LibraryMirror;
        final isPausedSymbol = MirrorSystem.getSymbol('_isPaused', lib);
        final executor = _newLoopExecutor(lib);
        final receivePort = createIsolateReceivePort();
        final subscription = receivePort.listen((_) {});

        _invokeIsolateCommandHandler(
          lib,
          'pause',
          executor.reflectee,
          subscription,
          receivePort,
          () {},
        );

        expect(executor.getField(isPausedSymbol).reflectee, isTrue);

        await subscription.cancel();
        receivePort.close();
      });

      test('handles resume command', () async {
        final lib = reflectClass(LevitLoopEngine).owner as LibraryMirror;
        final isPausedSymbol = MirrorSystem.getSymbol('_isPaused', lib);
        final executor = _newLoopExecutor(lib);
        final receivePort = createIsolateReceivePort();
        final subscription = receivePort.listen((_) {});

        executor.setField(isPausedSymbol, true);
        _invokeIsolateCommandHandler(
          lib,
          'resume',
          executor.reflectee,
          subscription,
          receivePort,
          () {},
        );

        expect(executor.getField(isPausedSymbol).reflectee, isFalse);

        await subscription.cancel();
        receivePort.close();
      });

      test('handles stop command', () async {
        final lib = reflectClass(LevitLoopEngine).owner as LibraryMirror;
        final isStoppedSymbol = MirrorSystem.getSymbol('_isStopped', lib);
        final executor = _newLoopExecutor(lib);
        final receivePort = createIsolateReceivePort();
        final subscription = receivePort.listen((_) {});
        var exited = false;

        _invokeIsolateCommandHandler(
          lib,
          'stop',
          executor.reflectee,
          subscription,
          receivePort,
          () => exited = true,
        );
        await Future<void>.delayed(Duration.zero);

        expect(executor.getField(isStoppedSymbol).reflectee, isTrue);
        expect(exited, isTrue);
      });
    });
  });

  group('loop lifetime contract', () {
    test('loop body finally finishes before owner releases its state',
        () async {
      final owner = _LoopOwner();
      final state = owner.own(0.lx);
      final entered = Completer<void>();
      final gate = Completer<void>();
      final observed = <bool>[];
      owner.loopEngine.startLoop('loop', () async {
        entered.complete();
        try {
          await gate.future;
        } finally {
          observed.add(state.isDisposed);
        }
      });
      await entered.future;
      var disposed = false;
      final cleanup = Future<void>.sync(
        owner.onClose,
      ).then((_) => disposed = true);
      await Future<void>.value();
      expect(disposed, isFalse);
      expect(state.isDisposed, isFalse);
      gate.complete();
      await cleanup;
      expect(observed, [false]);
      expect(state.isDisposed, isTrue);
    });

    test('bulk resume preserves explicit manual pause', () async {
      final engine = LevitLoopEngine();
      final manual = engine.registerService('manual', _Service());
      final automatic = engine.registerService('automatic', _Service());
      engine.pauseService('manual');
      engine.pauseAllServices();
      engine.resumeAllServices();
      expect(manual.resumes, 0);
      expect(automatic.resumes, 1);
      engine.resumeService('manual');
      expect(manual.resumes, 1);
      await engine.dispose();
    });

    test(
      'replacement requires awaited stop and cannot overlap its old body',
      () async {
        final engine = LevitLoopEngine();
        final gate = Completer<void>();
        engine.startLoop('loop', () => gate.future);
        expect(() => engine.startLoop('loop', () async {}), throwsStateError);
        final stopped = engine.stopService('loop');
        expect(() => engine.startLoop('loop', () async {}), throwsStateError);
        gate.complete();
        await stopped;
        engine.startLoop('loop', () async {});
        await engine.dispose();
      },
    );

    test('a loop cannot await disposal of its owner', () async {
      final owner = _LoopOwner();
      final checked = Completer<void>();
      owner.loopEngine.startLoop('loop', () async {
        expect(owner.onClose, throwsStateError);
        checked.complete();
        owner.loopEngine.requestCancel();
      });
      await checked.future;
      await owner.onClose();
    });
  });

  group('loop service pause stop', () {
    test(
      'registerService replaces existing service and tracks permanence',
      () async {
        final engine = LevitLoopEngine();
        final first = _TestService();
        final second = _TestService();

        engine.registerService('svc', first, permanent: true);
        await engine.stopService('svc');
        engine.registerService('svc', second);

        expect(first.stopCount, 1);

        engine.pauseAllServices();
        engine.resumeAllServices();

        expect(second.pauseCount, 1);
        expect(second.resumeCount, 1);

        await engine.dispose();
        expect(second.stopCount, 1);
      },
    );

    test(
      'pauseAllServices and resumeAllServices respect permanent services',
      () async {
        final engine = LevitLoopEngine();
        final permanent = _TestService();
        final regular = _TestService();

        engine.registerService('permanent', permanent, permanent: true);
        engine.registerService('regular', regular);

        engine.pauseAllServices();
        engine.resumeAllServices();

        expect(permanent.pauseCount, 0);
        expect(permanent.resumeCount, 0);
        expect(regular.pauseCount, 1);
        expect(regular.resumeCount, 1);

        engine.pauseAllServices(force: true);
        engine.resumeAllServices(force: true);

        expect(permanent.pauseCount, 1);
        expect(permanent.resumeCount, 1);

        await engine.dispose();
      },
    );
  });
}
