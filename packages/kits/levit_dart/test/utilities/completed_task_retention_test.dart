@TestOn('vm')
library;

import 'dart:developer';
import 'dart:isolate';

import 'package:levit_dart/tasks.dart';
import 'package:test/test.dart';
import 'package:vm_service/vm_service_io.dart';

class _Payload {
  int value = 42;
}

// Keep callback captures out of the test's own async frame.
Future<WeakReference<_Payload>> _runTasks(
  List<Future<int>> futures,
  List<LevitTaskExecution<int>> handles,
) async {
  final payload = _Payload();
  final engine = LevitTaskEngine(maxConcurrent: 1);
  int read(LevitTaskContext _) => payload.value;
  futures.add(engine.schedule<int>(read));
  handles.add(engine.submit<int>(read));
  await futures.single;
  await handles.single.result;
  await engine.dispose();
  return WeakReference(payload);
}

void main() {
  test('completed futures and handles release callback captures', () async {
    final futures = <Future<int>>[];
    final handles = <LevitTaskExecution<int>>[];
    final ref = await _runTasks(futures, handles);

    // Request a full collection instead of relying on allocation pressure.
    var info = await Service.getInfo();
    if (info.serverWebSocketUri == null) {
      info = await Service.controlWebServer(enable: true);
      addTearDown(() => Service.controlWebServer(enable: false));
    }
    final vm = await vmServiceConnectUri(info.serverWebSocketUri.toString());
    addTearDown(vm.dispose);
    final id = Service.getIsolateId(Isolate.current)!;
    await vm.getAllocationProfile(id, gc: true);
    expect(ref.target, isNull);

    handles.single.cancel();
    expect(await handles.single.result, 42);
    expect(await futures.single, 42);
  });
}
