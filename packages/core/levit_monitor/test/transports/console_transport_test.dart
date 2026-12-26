import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

void main() {
  group('LevitConsoleTransport formatting, filtering, and overrides', () {
    tearDown(() {
      LevitMonitor.setObfuscator(null);
    });

    test('formats every monitor event type with colors and emojis by default',
        () async {
      final lines = <String>[];
      final transport = LevitConsoleTransport(
        minLevel: LevitLogLevel.all,
        output: lines.add,
      );

      final rx = 0.lx.named('counter');
      final anon = 1.lx;
      final computed = LxComputed(() => rx.value * 2).named('doubled');
      final change = LevitReactiveChange<int>(
        timestamp: DateTime.now(),
        valueType: int,
        oldValue: 0,
        newValue: 1,
      );
      const ctx = LxListenerContext(type: 'Widget', id: 1);
      final dep = LevitDependency(builder: () => 'v', isLazy: true);

      final events = <LevitMonitorEvent>[
        LevitReactiveInitEvent(sessionId: 's', reactive: rx),
        LevitReactiveMetadataEvent(sessionId: 's', reactive: rx),
        LevitReactiveChangeEvent(sessionId: 's', reactive: rx, change: change),
        LevitReactiveChangeEvent(
            sessionId: 's', reactive: anon, change: change),
        LevitReactiveBatchEvent(
          sessionId: 's',
          change: LevitReactiveBatch([(rx, change)], batchId: 42),
        ),
        LevitReactiveDisposeEvent(sessionId: 's', reactive: rx),
        LevitReactiveGraphChangeEvent(
          sessionId: 's',
          reactive: computed,
          dependencies: [rx],
        ),
        LevitReactiveListenerAddedEvent(
          sessionId: 's',
          reactive: rx,
          context: ctx,
        ),
        LevitReactiveListenerRemovedEvent(
          sessionId: 's',
          reactive: rx,
          context: ctx,
        ),
        LevitReactiveErrorEvent(
          sessionId: 's',
          reactive: rx,
          error: StateError('boom'),
          stack: StackTrace.empty,
        ),
        LevitDependencyRegisterEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'root',
          key: 'k',
          info: dep,
          source: 'put',
        ),
        LevitDependencyResolveEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'root',
          key: 'k',
          info: dep,
          source: 'find',
        ),
        LevitDependencyDeleteEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'root',
          key: 'k',
          info: dep,
          source: 'delete',
        ),
        LevitDependencyInstanceCreateEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'root',
          key: 'k',
          info: dep,
        ),
        LevitDependencyInstanceReadyEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'root',
          key: 'k',
          info: dep,
          instance: 'ready',
        ),
        LevitScopeCreateEvent(
          sessionId: 's',
          scopeId: 2,
          scopeName: 'child',
          parentScopeId: 1,
        ),
        LevitScopeDisposeEvent(sessionId: 's', scopeId: 2, scopeName: 'child'),
        LevitSnapshotEvent(sessionId: 's', state: {'a': 1}),
        LevitCustomMonitorEvent(
          sessionId: 's',
          namespace: 'app',
          name: 'sync',
          level: LevitLogLevel.warning,
          attributes: {'ok': true},
          error: 'warn-err',
        ),
        LevitLogEvent(
          sessionId: 's',
          level: LevitLogLevel.error,
          data: 'log-msg',
          error: StateError('bad state'),
          stackTrace: StackTrace.fromString('frame 1'),
        ),
      ];

      for (final event in events) {
        transport.send(event);
      }

      expect(lines, hasLength(events.length));
      final joined = lines.join('\n');
      expect(joined, contains('INIT: counter'));
      expect(joined, contains('METADATA: counter'));
      expect(joined, contains('VAL: counter <int> -> 1'));
      expect(joined, contains('VAL: [anon] <int> -> 1'));
      expect(joined, contains('BATCH: 42 (1 changes)'));
      expect(joined, contains('DISPOSE: counter'));
      expect(joined, contains('GRAPH: doubled dependencies changed'));
      expect(joined, contains('LISTENER ADD: counter'));
      expect(joined, contains('Listener removed: counter'));
      expect(joined, contains('ERROR: counter'));
      expect(joined, contains('DI REGISTER: k in root#1 (put)'));
      expect(joined, contains('DI RESOLVE: k in root#1 (find)'));
      expect(joined, contains('DI DELETE: k from root#1 (delete)'));
      expect(joined, contains('DI CREATE: k'));
      expect(joined, contains('DI INIT: k'));
      expect(joined, contains('SCOPE CREATE: child#2 (Parent: 1)'));
      expect(joined, contains('SCOPE DISPOSE: child#2'));
      expect(joined, contains('Snapshot sent (1 items)'));
      expect(joined, contains('CUSTOM app:sync'));
      expect(joined, contains('LOG: log-msg'));
      expect(joined, contains('Error: Bad state: bad state'));
      expect(joined, contains('Stack: \nframe 1'));
      expect(joined, contains('\x1B[0m'));

      await transport.close();
      await rx.dispose();
      await anon.dispose();
      await computed.dispose();
    });

    test(
        'supports plain formatting, custom formatter, close no-op, and level overrides',
        () async {
      final lines = <String>[];
      final overrides = LevitLogLevelConfig(
        stateChange: LevitLogLevel.info,
        batch: LevitLogLevel.warning,
        reactiveInit: LevitLogLevel.info,
        reactiveDispose: LevitLogLevel.info,
        graphChange: LevitLogLevel.info,
        diRegister: LevitLogLevel.warning,
        diResolve: LevitLogLevel.info,
        diDelete: LevitLogLevel.warning,
        diCreate: LevitLogLevel.info,
        diInit: LevitLogLevel.info,
        listenerAdd: LevitLogLevel.info,
        listenerRemove: LevitLogLevel.info,
        reactiveError: LevitLogLevel.fatal,
      );

      final transport = LevitConsoleTransport(
        minLevel: LevitLogLevel.info,
        levelOverrides: overrides,
        colors: false,
        includeEmojis: false,
        output: lines.add,
      );

      final rx = 0.lx.named('counter');
      final change = LevitReactiveChange<int>(
        timestamp: DateTime.now(),
        valueType: int,
        oldValue: 0,
        newValue: 2,
      );
      final dep = LevitDependency(instance: 'x');

      // Filtered below minLevel
      transport.send(
        LevitLogEvent(sessionId: 's', level: LevitLogLevel.debug, data: 'skip'),
      );
      expect(lines, isEmpty);

      // Promoted via levelOverrides
      transport.send(LevitReactiveChangeEvent(
          sessionId: 's', reactive: rx, change: change));
      transport.send(LevitReactiveBatchEvent(
          sessionId: 's', change: LevitReactiveBatch([])));
      transport.send(LevitReactiveInitEvent(sessionId: 's', reactive: rx));
      transport.send(LevitReactiveDisposeEvent(sessionId: 's', reactive: rx));
      transport.send(LevitReactiveGraphChangeEvent(
          sessionId: 's', reactive: rx, dependencies: []));
      transport.send(LevitDependencyRegisterEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'r',
          key: 'k',
          info: dep,
          source: 'put'));
      transport.send(LevitDependencyResolveEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'r',
          key: 'k',
          info: dep,
          source: 'find'));
      transport.send(LevitDependencyDeleteEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'r',
          key: 'k',
          info: dep,
          source: 'del'));
      transport.send(LevitDependencyInstanceCreateEvent(
          sessionId: 's', scopeId: 1, scopeName: 'r', key: 'k', info: dep));
      transport.send(LevitDependencyInstanceReadyEvent(
          sessionId: 's',
          scopeId: 1,
          scopeName: 'r',
          key: 'k',
          info: dep,
          instance: 'x'));
      transport.send(LevitReactiveListenerAddedEvent(
          sessionId: 's', reactive: rx, context: null));
      transport.send(LevitReactiveListenerRemovedEvent(
          sessionId: 's', reactive: rx, context: null));
      transport.send(LevitReactiveErrorEvent(
          sessionId: 's', reactive: rx, error: 'e', stack: null));

      expect(lines, hasLength(13));
      expect(lines.first, startsWith('[INFO] VAL: counter'));
      expect(lines.last, startsWith('[FATAL] ERROR: counter'));
      expect(lines.every((l) => !l.contains('\x1B[')), isTrue);

      await transport.close();
      transport.send(
        LevitLogEvent(
            sessionId: 's', level: LevitLogLevel.error, data: 'after-close'),
      );
      expect(lines, hasLength(13));
      await rx.dispose();
    });

    test('obfuscates sensitive values and listener contexts', () async {
      final lines = <String>[];
      final transport = LevitConsoleTransport(
        minLevel: LevitLogLevel.all,
        formatter: (level, message) => '${level.name}:$message',
        output: lines.add,
      );

      final secret = 'top-secret'.lxVar(name: 'password', isSensitive: true);
      const ctx = LxListenerContext(type: 'SecretWidget', id: 9);

      transport.send(LevitReactiveInitEvent(sessionId: 's', reactive: secret));
      transport.send(
        LevitReactiveChangeEvent(
          sessionId: 's',
          reactive: secret,
          change: LevitReactiveChange<String>(
            timestamp: DateTime.now(),
            valueType: String,
            oldValue: 'top-secret',
            newValue: 'rotated-secret',
          ),
        ),
      );
      transport.send(
        LevitReactiveListenerAddedEvent(
          sessionId: 's',
          reactive: secret,
          context: ctx,
        ),
      );
      transport.send(
        LevitReactiveListenerRemovedEvent(
          sessionId: 's',
          reactive: secret,
          context: ctx,
        ),
      );

      final output = lines.join('\n');
      expect(output, contains('***'));
      expect(output, isNot(contains('top-secret')));
      expect(output, isNot(contains('rotated-secret')));
      expect(output, isNot(contains('SecretWidget')));

      await transport.close();
      await secret.dispose();
    });

    test(
        'LevitLogLevel enum defines monotonic severity values and default config is null',
        () {
      const config = LevitLogLevelConfig();
      expect(config.stateChange, isNull);
      expect(config.diRegister, isNull);
      expect(LevitLogLevel.all.value, lessThan(LevitLogLevel.trace.value));
      expect(LevitLogLevel.trace.value, lessThan(LevitLogLevel.debug.value));
      expect(LevitLogLevel.debug.value, lessThan(LevitLogLevel.info.value));
      expect(LevitLogLevel.info.value, lessThan(LevitLogLevel.warning.value));
      expect(LevitLogLevel.warning.value, lessThan(LevitLogLevel.error.value));
      expect(LevitLogLevel.error.value, lessThan(LevitLogLevel.fatal.value));
      expect(LevitLogLevel.fatal.value, lessThan(LevitLogLevel.off.value));
    });
  });
}
