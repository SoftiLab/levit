import 'dart:async';
import 'dart:convert';

import 'package:levit/levit.dart';
import 'package:levit_monitor/levit_monitor.dart';
import 'package:levit_monitor/spi.dart';
import 'package:test/test.dart';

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
    scope.bindExisting<_Editor, _AliasedEditor>();
    scope.bindExisting<_Editor, _AliasedEditor>(tag: 'draft');
    super.didAttachToScope(scope, key: key);
  }
}

void main() {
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
    final console =
        LevitConsoleTransport(minLevel: LevitLogLevel.error, output: lines.add);
    addTearDown(console.close);
    LevitMonitor.setFilter((event) {
      if (event.toJson()['type'] == 'di_instance_init_failed') {
        console.send(event);
      }
      return true;
    });
    addTearDown(() => LevitMonitor.setFilter(null));
    scope.lazyPut(() => _Editor(failAt: 'attach'), isFactory: true);
    expect(() => scope.find<_Editor>(), throwsStateError);
    final failure =
        monitor.history.singleWhere((e) => e.type == 'di_instance_init_failed');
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
          scope.lazyPutAsync(() async => build(), isFactory: true);
        } else {
          scope.lazyPut(build, isFactory: true);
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
              monitor.history.where((e) => e.type == 'di_instance_init_failed'),
              hasLength(1));
          expect(
              jsonEncode(monitor.history), isNot(contains('private failure')));
          final replay = LevitStateSnapshot();
          for (final event in monitor.history) {
            replay.applyEnvelope(event);
          }
          final pending = LevitSnapshotDiagnostics.analyze(replay).single;
          expect(pending.code, 'pending_initializations');
          expect(pending.details['scopes'].single['pendingInitializations'], 1);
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
    expect(() => scope.put(() => _Editor(failAt: 'attach')), throwsStateError);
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
}
