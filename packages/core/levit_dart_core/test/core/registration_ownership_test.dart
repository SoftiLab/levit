import 'dart:async';

import 'package:levit_dart_core/levit_dart_core.dart';
import 'package:test/test.dart';

class _Client extends LevitController {
  final String configured = Levit.find<String>();
  final initialized = Completer<String>();
  @override
  Future<void> onInit() async {
    super.onInit();
    await Future<void>.delayed(Duration.zero);
    initialized.complete(Levit.find<String>());
  }
}

void main() {
  for (final first in ['A', 'B']) {
    test('parent lazy dependencies use their owner when $first looks up first',
        () async {
      final app = Levit.createScope('app')
        ..put<String>(() => 'app')
        ..lazyPut(_Client.new)
        ..lazyPutAsync<String>(() async {
          await Future<void>.delayed(Duration.zero);
          return Levit.find<String>();
        }, tag: 'async')
        ..lazyPut<String>(() => Levit.find<String>(),
            tag: 'factory', isFactory: true);
      final child = app.createScope(first)..put<String>(() => first);
      final other = app.createScope('other')..put<String>(() => 'other');
      final client = child.run(() => Levit.find<_Client>());
      expect(client.configured, 'app');
      expect(await client.initialized.future, 'app');
      expect(
          await child.run(() => Levit.findAsync<String>(tag: 'async')), 'app');
      expect(child.run(() => Levit.find<String>(tag: 'factory')), 'app');
      await child.dispose();
      expect(other.run(() => Levit.find<_Client>()), same(client));
      expect(other.run(() => Levit.find<String>()), 'other');
      await app.dispose();
    });
  }

  test('direct reactive execution cannot dispose its own scope', () async {
    final scope = Levit.createScope('active');
    final result = scope.put(() => LxComputed.async(() async {
          await Future<void>.value();
          expect(scope.dispose, throwsStateError);
          return 7;
        }));
    expect(await result.wait, 7);
    expect(scope.isClosing, isFalse);
    await scope.dispose();
    expect(result.isDisposed, isTrue);
  });

  test('direct registrations unbind their streams at scope disposal', () async {
    Levit.disableAutoLinking();
    addTearDown(Levit.enableAutoLinking);
    final scope = Levit.createScope('feature');
    final events = StreamController<int>.broadcast();
    final value = scope.put(() => LxVar(0)..bind(events.stream));
    expect(events.hasListener, isTrue);
    await scope.dispose();
    expect(events.hasListener, isFalse);
    expect(value.isDisposed, isTrue);
    await events.close();
  });

  test(
      'releasing a reactive factory result preserves its siblings until deletion',
      () async {
    final scope = Levit.createScope('feature')
      ..lazyPut(() => 0.lx, isFactory: true);
    final first = scope.find<LxVar<int>>();
    final other = scope.find<LxVar<int>>();
    expect(await scope.releaseFactoryInstance(first), isTrue);
    expect(first.isDisposed, isTrue);
    expect(other.isDisposed, isFalse);
    await scope.delete<LxVar<int>>();
    expect(other.isDisposed, isTrue);
    await scope.dispose();
  });
}
