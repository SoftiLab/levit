import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

void main() {
  test('a store closes before the stores and services its builder used',
      () async {
    final scope = Levit.createScope('order');
    final closed = <String>[];
    LevitStore<String> track(String name, void Function(LevitRef ref) use) =>
        LevitStore((ref) {
          use(ref);
          ref.onDispose(() => closed.add(name));
          return name;
        });
    final database = track('database', (_) {});
    final repository = track('repository', (ref) => ref.findStore(database));
    final session = LevitStore.async((ref) async {
      await Future<void>.delayed(Duration.zero);
      ref.findStore(repository);
      ref.onDispose(() => closed.add('session'));
      return 1;
    });

    await scope.findAsyncStore(session);
    await scope.dispose();

    expect(closed, ['session', 'repository', 'database']);
  });
}
