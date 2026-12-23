import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class _Recorder extends LevitReactiveMiddleware {
  final visible = <Object?>[];

  @override
  void Function(LxReactive)? get onInit => (reactive) {
        if (!reactive.isSensitive) visible.add(reactive.value);
      };

  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        if (!reactive.isSensitive) visible.add(change.newValue);
        next(value);
      };
}

void main() {
  test('derived values never expose a secret to initialization or changes', () {
    final token = LxVar('secret-1', isSensitive: true);
    final recorder = _Recorder();
    Lx.addMiddleware(recorder);
    addTearDown(() => Lx.removeMiddleware(recorder));

    final header = LxComputed(() => 'Bearer ${token.value}');
    final length = token.select((value) => value.length);
    header.addListener(() {});
    length.addListener(() {});
    token.value = 'secret-22';

    expect(header.value, 'Bearer secret-22');
    expect(header.isSensitive, isTrue);
    expect(length.isSensitive, isTrue);
    expect(header.toString(), 'LxComputed(***)');
    expect(recorder.visible, isEmpty);
  });

  test('sensitivity passes through chains, collections and declared values',
      () {
    final plain = 'x'.lx;
    final keys = LxList<String>(initial: ['k'], isSensitive: true);
    final public = <String>['p'].lx;
    final declared = LxComputed(() => 'd${plain.value}', isSensitive: true);

    expect(LxComputed(() => LxComputed(() => keys[0]).value).isSensitive, true);
    expect(LxComputed(() => declared.value).isSensitive, isTrue);
    expect(LxComputed(() => public[0] + plain.value).isSensitive, isFalse);
  });

  test('a branch that starts reading a secret becomes sensitive first', () {
    final signedIn = false.lx;
    final token = LxVar('secret', isSensitive: true);
    final observed = LxComputed(() => signedIn.value ? token.value : 'guest');
    final unobserved = LxComputed(() => signedIn.value ? token.value : 'guest');
    observed.addListener(() {});
    expect(observed.isSensitive, isFalse);
    expect('$unobserved', 'LxComputed(guest)');

    signedIn.value = true;

    expect(observed.value, 'secret');
    expect(observed.isSensitive, isTrue);
    expect('$unobserved', 'LxComputed(***)');
  });

  test('async computed values inherit sensitivity before publishing', () async {
    final token = LxVar('secret', isSensitive: true);
    final recorder = _Recorder();
    final profile = LxAsyncComputed(() async {
      await Future<void>.delayed(Duration.zero);
      return 'profile of ${token.value}';
    });
    profile.addListener(() {});
    Lx.addMiddleware(recorder);
    addTearDown(() => Lx.removeMiddleware(recorder));

    expect(await profile.wait, 'profile of secret');
    expect(profile.isSensitive, isTrue);
    expect(recorder.visible, isEmpty);
    await profile.close();
  });

  test('declaring a derived value visible stops inheritance', () {
    final token = LxVar<String?>('secret', isSensitive: true);
    final signedIn = LxComputed(() => token.value != null)..isSensitive = false;
    signedIn.addListener(() {});

    token.value = null;

    expect(signedIn.value, isFalse);
    expect(signedIn.isSensitive, isFalse);
    expect('$signedIn', 'LxComputed(false)');
  });

  group('An async computed that reads an unobserved computed after an await',
      () {
    test('is sensitive before its result is published', () async {
      final recorder = _Recorder();
      Lx.addMiddleware(recorder);
      addTearDown(() => Lx.removeMiddleware(recorder));
      final token = LxComputed(() => 'secret', isSensitive: true);
      final header = LxAsyncComputed(() async {
        await null;
        return 'Bearer ${token.value}';
      });

      expect(await header.wait, 'Bearer secret');
      expect(header.isSensitive, isTrue);
      expect(recorder.visible.whereType<LxSuccess<String>>(), isEmpty);
    });

    test('runs again when that computed is refreshed', () async {
      var setting = 1;
      final config = LxComputed(() => setting);
      final result = LxAsyncComputed(() async {
        await null;
        return config.value;
      });
      result.addListener(() {});
      expect(await result.wait, 1);

      setting = 2;
      config.refresh();

      expect(await result.wait, 2);
      await result.close();
    });
  });
}
