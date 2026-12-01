import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/inspector_scope.dart';
import 'package:levit_devtools_extension/src/controller/inspector_session_controller.dart';
import 'package:levit_devtools_extension/src/controller/timeline_controller.dart';
import 'package:levit_flutter/levit_testing.dart';
import 'package:levit_monitor/spi.dart';

import 'inspector_controller_test.dart' show FakeDevToolsClient;

void main() {
  test('paused and replayed changes produce one hit in the original session',
      () async {
    final runtime = LevitStateSnapshot();
    LevitEventEnvelope change(int seq, double value) => LevitEventEnvelope({
          'sessionId': 'first',
          'seq': seq,
          'type': 'state_change',
          'category': 'state',
          'reactiveId': '7',
          'name': 'progress',
          'newValue': '$value',
          'typedValue': value,
        });
    runtime.applyEnvelope(change(1, 0));
    LevitRemoteSnapshotResult remote(String session) =>
        LevitRemoteSnapshotResult(
          attached: true,
          snapshot: {...runtime.toJson(), 'sessionId': session},
        );

    final testScope = LevitTestScope(name: 'watch_refresh');
    addTearDown(testScope.close);
    final scope = testScope.scope;
    final client = scope.put<FakeDevToolsClient>(
      () => FakeDevToolsClient(snapshotResult: remote('first')),
    );
    configureInspectorScope(scope, client: client);

    final session = scope.find<InspectorSessionController>();
    final timeline = scope.find<TimelineController>();

    await Future<void>.delayed(Duration.zero);
    session.armWatch(7, '>', '1');
    session.togglePause();
    final overshoot = change(2, 1.5), recovered = change(3, 1);
    client.eventStream
      ..add(overshoot)
      ..add(recovered);
    await Future<void>.delayed(Duration.zero);
    final rule = session.watchList!.watches.single;
    expect(rule.toJson()['hitCount'], 1);
    runtime
      ..applyEnvelope(overshoot)
      ..applyEnvelope(recovered);
    client
      ..snapshotResult = remote('first')
      ..history = [overshoot, recovered];
    await session.refresh();
    session.togglePause();
    expect(rule.toJson()['hitCount'], 1);
    expect(session.snapshot.variables[7]?.value, '1.0');
    session.togglePause();
    client.eventStream.add(LevitEventEnvelope({
      'sessionId': 'first',
      'seq': 4,
      'type': 'reactive_dispose',
      'reactiveId': '7',
    }));
    await Future<void>.delayed(Duration.zero);
    expect(rule.toJson()['ended'], true);
    expect(() => session.armWatch(7, '==', '1'), throwsStateError);
    expect(session.snapshot.variables, contains(7));
    session.togglePause();
    expect(session.snapshot.variables, isEmpty);
    client.snapshotResult = remote('second');
    await session.refresh();
    expect(session.watchList!.watches, isEmpty);
    expect(timeline.filteredTimeline, isEmpty);
  });
}
