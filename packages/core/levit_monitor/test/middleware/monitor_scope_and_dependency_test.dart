import 'dart:async';
import 'dart:convert';

import 'package:levit/levit.dart';
import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

import 'monitor_middleware_lifecycle_test.dart';

class _Editor extends LevitScopeDisposable {
  _Editor({this.failAt, this.onCloseGate});
  final String? failAt;
  final Completer<void>? onCloseGate;

  @override
  void onInit() {
    if (failAt == 'init') throw StateError('private failure');
  }

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    if (failAt == 'attach') throw StateError('private failure');
  }

  @override
  FutureOr<void> onClose() => onCloseGate?.future;
}

class _AliasedEditor extends _Editor {
  _AliasedEditor() : super(failAt: 'attach');

  @override
  void didAttachToScope(LevitScope scope, {String? key}) {
    scope.alias<_Editor, _AliasedEditor>();
    scope.alias<_Editor, _AliasedEditor>(tag: 'draft');
    super.didAttachToScope(scope, key: key);
  }
}

class _Sink extends LevitTransport {
  final events = <LevitMonitorEvent>[];
  @override
  void send(LevitMonitorEvent event) => events.add(event);
}

class _ClosingResource extends LevitScopeDisposable {
  final release = Completer<void>();
  @override
  Future<void> onClose() => release.future;
}

void main() {
  group('monitor scope lifecycle', () {
    group('LevitMonitorMiddleware Scope Lifecycle', () {
      late LevitMonitorMiddleware middleware;
      late MockTransport transport;

      setUp(() {
        transport = MockTransport();
        middleware = LevitMonitorMiddleware(transport: transport);
        middleware.enable();
      });

      tearDown(() {
        middleware.disable();
      });

      test('captures scope creation', () async {
        // Create a root scope
        final rootScope = LevitScope.root('test_root');
        await Future.delayed(Duration.zero);

        final events = transport.events.where(
          (event) => event.toJson()['type'] == 'scope_create',
        );
        expect(events, isNotEmpty);

        final event = events.firstWhere(
          (e) => e.toJson()['scopeName'] == 'test_root',
        );
        expect(event.toJson()['parentScopeId'], isNull);

        // Create a child scope
        final _ = rootScope.createScope('child_scope');
        await Future.delayed(Duration.zero);

        final childEvents = transport.events
            .where((event) => event.toJson()['type'] == 'scope_create')
            .where((e) => e.toJson()['scopeName'] == 'child_scope');
        expect(childEvents, isNotEmpty);
        expect(
            childEvents.first.toJson()['parentScopeId'], equals(rootScope.id));
      });

      test('captures scope disposal', () async {
        final scope = LevitScope.root('disposable_scope');
        await Future.delayed(Duration.zero);

        scope.dispose();
        await Future.delayed(Duration.zero);

        final createEvent = transport.events
            .where((event) => event.toJson()['type'] == 'scope_create')
            .firstWhere((e) => e.toJson()['scopeName'] == 'disposable_scope');

        final disposeEvents = transport.events.where(
          (event) => event.toJson()['type'] == 'scope_dispose',
        );
        expect(disposeEvents, isNotEmpty);

        final event = disposeEvents.firstWhere(
          (e) => e.toJson()['scopeId'] == createEvent.toJson()['scopeId'],
        );
        expect(event.toJson()['scopeName'], equals('disposable_scope'));
      });
    });
  });

  group('dependency init outcome', () {
    late LevitMonitorMiddleware monitor;
    late LevitScope scope;
    setUp(() {
      monitor = LevitMonitorMiddleware(
          transport: LevitMultiTransport([]), historyCapacity: 100)
        ..enable();
      scope = LevitScope.root('editor');
    });
    tearDown(() async {
      await scope.dispose();
      await monitor.close();
    });

    String? status() =>
        (monitor.snapshot['dependencies'] as List).singleOrNull?['status']
            as String?;

    test(
        'failed setup is reported without exception text to logs and diagnostics',
        () async {
      final lines = <String>[];
      final console = LevitConsoleTransport(
          minLevel: LevitLogLevel.error, output: lines.add);
      addTearDown(console.close);
      LevitMonitor.setFilter((event) {
        if (event.toJson()['type'] == 'di_instance_init_failed') {
          console.send(event);
        }
        return true;
      });
      addTearDown(() => LevitMonitor.setFilter(null));
      scope.putFactory(() => _Editor(failAt: 'attach'));
      expect(() => scope.find<_Editor>(), throwsStateError);
      final failure = monitor.history
          .singleWhere((e) => e.type == 'di_instance_init_failed');
      console.send(LevitFrozenMonitorEvent(failure));
      expect(lines, hasLength(2));
      expect(lines.join(), isNot(contains('private failure')));
      final summary = LevitSnapshotDiagnostics.extractErrorSummary(failure) ??
          fail('Missing setup failure summary');
      expect(summary['scopeId'], scope.id);
      expect(summary['key'], '_Editor');
      expect(summary['seq'], failure.seq);
      expect(summary.containsKey('error'), isFalse);
    });

    for (final hook in ['init', 'attach']) {
      for (final path in ['find', 'findAsync', 'async builder']) {
        test('$path only reports ready after $hook succeeds', () async {
          final gate = Completer<void>();
          var succeed = false;
          _Editor build() =>
              succeed ? _Editor() : _Editor(failAt: hook, onCloseGate: gate);
          if (path == 'async builder') {
            scope.putFactoryAsync(() async => build());
          } else {
            scope.putFactory(build);
          }
          Future<void> fail() async {
            if (path == 'find') {
              expect(() => scope.find<_Editor>(), throwsStateError);
            } else {
              await expectLater(scope.findAsync<_Editor>(), throwsStateError);
            }
          }

          try {
            await fail();
            expect(status(), 'registered');
            expect(monitor.history.where((e) => e.type == 'di_instance_init'),
                isEmpty);
            expect(
                monitor.history
                    .where((e) => e.type == 'di_instance_init_failed'),
                hasLength(1));
            expect(jsonEncode(monitor.history),
                isNot(contains('private failure')));
            final replay = LevitStateSnapshot();
            for (final event in monitor.history) {
              replay.applyEnvelope(event);
            }
            final pending = LevitSnapshotDiagnostics.analyze(replay).single;
            expect(pending.code, 'pending_initializations');
            expect(
                pending.details['scopes'].single['pendingInitializations'], 1);
          } finally {
            gate.complete();
          }
          await scope.waitForInitialization();
          expect(status(), 'registered');
          succeed = true;
          await scope.findAsync<_Editor>();
          expect(status(), 'active');
          succeed = false;
          await fail();
          await scope.waitForInitialization();
          expect(status(), 'active');
          expect(monitor.history.where((e) => e.type == 'di_instance_init'),
              hasLength(1));
        });
      }
    }

    test(
        'failed eager attachment removes each alias once from live and replayed state',
        () async {
      expect(() => scope.put(_AliasedEditor.new), throwsStateError);
      await scope.waitForInitialization();
      expect(monitor.snapshot['dependencies'], isEmpty);
      final replay = LevitStateSnapshot();
      final deleted = <String>[];
      for (final event in monitor.history) {
        replay.applyEnvelope(event);
        if (event.type == 'di_delete') {
          expect(event.data['source'], 'deleteAlias');
          deleted.add(event.data['key'] as String);
        }
      }
      expect(deleted, unorderedEquals(['_Editor', '_Editor_draft']));
      expect(replay.dependencies, isEmpty);
      expect(replay.scopes.values.single.pendingInitializations, 0);
      expect(replay.scopes.values.single.progress['registrations'], isEmpty);
    });

    test('failed eager registration disappears and lazy registration can retry',
        () async {
      expect(
          () => scope.put(() => _Editor(failAt: 'attach')), throwsStateError);
      expect(status(), isNull);
      expect(monitor.snapshot['scopes'].single['progress']['registrations'],
          isEmpty);
      var first = true;
      scope.lazyPut(() => _Editor(failAt: first ? 'init' : null));
      expect(() => scope.find<_Editor>(), throwsStateError);
      expect(status(), 'registered');
      first = false;
      scope.find<_Editor>();
      expect(status(), 'active');
    });
  });

  group('scope progress reporting', () {
    test('v1 preserves field order and each registration flag independently',
        () async {
      final description = LevitScopeDescription(
        id: 7,
        name: 'route',
        isClosing: true,
        isDisposed: false,
        pendingInitializations: 3,
        ancestry: const [LevitScopeIdentity(1, 'app')],
        ownedChildren: const [LevitScopeIdentity(8, 'child')],
        registrations: const [
          LevitRegistrationDescription(key: 'a', type: 'A', isFactory: true),
          LevitRegistrationDescription(
              key: 'b', type: 'B', isAsync: true, pendingInitializations: 2),
          LevitRegistrationDescription(key: 'c', type: 'C', isLazy: true),
          LevitRegistrationDescription(key: 'd', type: 'D', permanent: true),
          LevitRegistrationDescription(
              key: 'e', type: 'E', isInstantiated: true, ownedInstances: 1),
          LevitRegistrationDescription(
              key: 'f', type: 'F', aliasOf: 'e', isClosing: true),
        ],
      );
      // A literal wire record catches paired changes to the writer and reader.
      const wire = [
        7,
        'route',
        1,
        3,
        [
          [1, 'app']
        ],
        [
          [8, 'child']
        ],
        [
          ['a', 'A', null, 1, 0, 0],
          ['b', 'B', null, 2, 2, 0],
          ['c', 'C', null, 4, 0, 0],
          ['d', 'D', null, 8, 0, 0],
          ['e', 'E', null, 16, 0, 1],
          ['f', 'F', 'e', 32, 0, 0],
        ],
      ];
      final sink = _Sink();
      final monitor = LevitMonitorMiddleware(transport: sink)..enable();
      addTearDown(monitor.close);
      monitor.onScopeProgress(description);
      await monitor.flush();
      final event = sink.events.single.toJson();
      expect(event['version'], 1);
      expect(event['scope'], wire);

      final replay = LevitStateSnapshot()
        ..applyEnvelope(LevitEventEnvelope({
          'type': 'scope_progress',
          'version': 1,
          'seq': 1,
          'scope': wire,
        }));
      expect(replay.scopes[7]!.progress, description.toJson());
    });

    test(
      'terminal disposal replaces empty progress only after real cleanup',
      () async {
        for (final fail in [false, true]) {
          final sink = _Sink();
          final monitor = LevitMonitorMiddleware(transport: sink)..enable();
          final scope = LevitScope.root('closing');
          final resource = scope.put(_ClosingResource.new);
          final closing = scope.dispose();
          final completion = expectLater(
            closing,
            fail ? throwsA(isA<LevitDisposalException>()) : completes,
          );
          await monitor.flush();
          expect(
            sink.events
                .any((event) => event.toJson()['type'] == 'scope_dispose'),
            isFalse,
          );
          final progress =
              (monitor.snapshot['scopes'] as List).single['progress'] as Map;
          expect(progress['isClosing'], isTrue);
          expect(
              (progress['registrations'] as List).single['isClosing'], isTrue);
          if (fail) {
            resource.release.completeError(StateError('cleanup failed'));
          } else {
            resource.release.complete();
          }
          await completion;
          await monitor.flush();
          expect(sink.events.last.toJson()['type'], 'scope_dispose');
          expect(monitor.snapshot['scopes'], isEmpty);
          expect(monitor.droppedEvents, 0);
          for (final event in sink.events) {
            final wire = event.toJson();
            if (wire['type'] == 'scope_progress') {
              expect(((wire['scope'] as List)[2] as int) & 2, 0);
            }
            if (wire['type'] == 'scope_create' ||
                wire['type'] == 'scope_dispose') {
              expect(wire.containsKey('isFactory'), isFalse);
              expect(wire.containsKey('key'), isFalse);
              expect(wire['scopeName'], 'closing');
            }
          }
          await monitor.close();
        }
      },
    );

    test(
      'only identical progress is suppressed; ownership and cleanup changes survive',
      () async {
        final sink = _Sink();
        final monitor = LevitMonitorMiddleware(
          transport: sink,
          historyCapacity: 20,
        )..enable();
        LevitScopeDescription progress({
          int pending = 0,
          bool closing = false,
          bool disposed = false,
          int? ancestor = 2,
          bool child = false,
          bool registration = true,
        }) =>
            LevitScopeDescription(
              id: 1,
              name: 'feature',
              isClosing: closing,
              isDisposed: disposed,
              pendingInitializations: pending,
              ancestry: [
                if (ancestor != null) LevitScopeIdentity(ancestor, 'parent'),
              ],
              ownedChildren: [if (child) const LevitScopeIdentity(3, 'child')],
              registrations: [
                if (registration)
                  LevitRegistrationDescription(
                    key: 'repo',
                    type: 'Repository',
                    pendingInitializations: pending,
                    isClosing: closing,
                    isFactory: pending > 0,
                    isAsync: pending > 0,
                    isLazy: pending > 0,
                    permanent: pending > 0,
                    isInstantiated: closing,
                    ownedInstances: closing ? 2 : 0,
                  ),
                if (child)
                  const LevitRegistrationDescription(
                    key: 'alias',
                    type: 'Api',
                    aliasOf: 'repo',
                  ),
              ],
            );
        final states = [
          progress(),
          progress(pending: 1),
          progress(pending: 1, closing: true),
          progress(closing: true),
          progress(closing: true, ancestor: 4),
          progress(closing: true, ancestor: 4, child: true),
          progress(closing: true, pending: 1, registration: false),
          progress(closing: true, disposed: true),
          progress(ancestor: null),
        ];
        for (final state in states) {
          monitor.onScopeProgress(state);
          monitor.onScopeProgress(state);
        }
        await monitor.flush();
        expect(sink.events.length, states.length);
        expect(monitor.history.length, states.length);
        expect(monitor.droppedEvents, 0);
        for (var i = 0; i < states.length; i++) {
          // Each event reconstructs the complete state in isolation. Missing older
          // events never turns the compact representation into a partial delta.
          final replay = LevitStateSnapshot()..applyEvent(sink.events[i]);
          expect(replay.scopes[1]!.progress, states[i].toJson());
          final wire = sink.events[i].toJson();
          expect(wire['type'], 'scope_progress');
          expect(() => (wire['scope'] as List).clear(), throwsUnsupportedError);
        }
        final latest = (monitor.snapshot['scopes'] as List).single as Map;
        expect(latest['progress'], states.last.toJson());
        final unsupported = LevitEventEnvelope({
          ...sink.events.first.toJson(),
          'version': 2,
        });
        expect(
          () => LevitStateSnapshot().applyEnvelope(unsupported),
          throwsFormatException,
        );
        await monitor.close();
      },
    );
  });
}
