import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

void main() {
  final owner = Object();

  R asOwner<R>(R Function() body) =>
      runZoned(body, zoneValues: {LxSpi.triggerOwnerZoneKey: owner});

  setUp(LxSpi.enterTriggerOwner);
  tearDown(LxSpi.exitTriggerOwner);

  test('listeners of an owner write are marked and the owner is not', () {
    final source = 0.lx;
    final marks = <bool>[];
    source.addListener(() => marks.add(LxSpi.isTriggeredBy(owner)));

    asOwner(() {
      source.value++;
      Lx.batch(() {
        source.value++;
        expect(LxSpi.isTriggeredBy(owner), isFalse);
      });
      expect(LxSpi.isTriggeredBy(owner), isFalse);
    });

    expect(marks, [true, true]);
  });

  test('the mark survives an await in the listener and an async batch',
      () async {
    final source = 0.lx;
    final marks = <bool>[];
    source.addListener(() async {
      await null;
      marks.add(LxSpi.isTriggeredBy(owner));
    });

    await asOwner(() async {
      source.value++;
      await Lx.batchAsync(() async => source.value++);
      expect(LxSpi.isTriggeredBy(owner), isFalse);
    });
    await Future<void>.delayed(Duration.zero);

    expect(marks, [true, true]);
  });

  test('a write outside any owner is not marked', () {
    final source = 0.lx;
    final marks = <bool>[];
    source.addListener(() => marks.add(LxSpi.isTriggeredBy(owner)));
    source.value++;
    expect(marks, [false]);
  });

  test('a callback run as triggered work is marked across an await', () async {
    final marked = await LxSpi.runTriggered(owner, () async {
      await null;
      return LxSpi.isTriggeredBy(owner);
    });

    expect(marked, isTrue);
    expect(LxSpi.isTriggeredBy(owner), isFalse);
  });
}
