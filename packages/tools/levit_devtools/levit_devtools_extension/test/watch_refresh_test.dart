import 'package:flutter_test/flutter_test.dart';
import 'package:levit_devtools_extension/src/client/devtools_client.dart';
import 'package:levit_devtools_extension/src/controller/inspector_controller.dart';
import 'package:levit_flutter/levit_flutter.dart';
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
            snapshot: {...runtime.toJson(), 'sessionId': session});
    final client = FakeDevToolsClient(snapshotResult: remote('first'));
    final scope = Levit.createScope('watch_refresh');
    addTearDown(scope.dispose);
    final inspector = scope.put(() => LevitInspectorController(client));
    await Future<void>.delayed(Duration.zero);
    inspector.armWatch(7, '>', '1');
    inspector.togglePause();
    final overshoot = change(2, 1.5), recovered = change(3, 1);
    client.eventStream
      ..add(overshoot)
      ..add(recovered);
    await Future<void>.delayed(Duration.zero);
    final rule = inspector.watchList!.watches.single;
    expect(rule.toJson()['hitCount'], 1);
    runtime
      ..applyEnvelope(overshoot)
      ..applyEnvelope(recovered);
    client
      ..snapshotResult = remote('first')
      ..history = [overshoot, recovered];
    await inspector.refresh();
    inspector.togglePause();
    expect(rule.toJson()['hitCount'], 1);
    expect(inspector.snapshot.variables[7]?.value, '1.0');
    inspector.togglePause();
    client.eventStream.add(LevitEventEnvelope({
      'sessionId': 'first',
      'seq': 4,
      'type': 'reactive_dispose',
      'reactiveId': '7',
    }));
    await Future<void>.delayed(Duration.zero);
    expect(rule.toJson()['ended'], true);
    expect(() => inspector.armWatch(7, '==', '1'), throwsStateError);
    expect(inspector.snapshot.variables, contains(7));
    inspector.togglePause();
    expect(inspector.snapshot.variables, isEmpty);
    client.snapshotResult = remote('second');
    await inspector.refresh();
    expect(inspector.watchList!.watches, isEmpty);
    expect(inspector.filteredTimeline, isEmpty);
  });
}
