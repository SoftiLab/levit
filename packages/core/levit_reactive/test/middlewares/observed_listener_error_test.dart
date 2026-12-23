import 'dart:async';

import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_reactive/spi.dart';
import 'package:test/test.dart';

class _Observer extends LevitReactiveMiddleware
    implements LevitReactiveErrorObserver {
  _Observer(this.seen);
  final List<Object> seen;

  @override
  void Function(Object, StackTrace?, LxReactive?) get onReactiveError =>
      (error, _, __) => seen.add(error);
}

class _Handler extends LevitReactiveMiddleware {
  _Handler(this.seen);
  final List<Object> seen;

  @override
  void Function(Object, StackTrace?, LxReactive?) get onReactiveError =>
      (error, _, __) => seen.add(error);
}

void main() {
  late List<Object> seen;
  late List<Object> uncaught;
  late LxInt source;

  setUp(() {
    seen = [];
    uncaught = [];
    source = 0.lx;
    Lx.addMiddleware(_Observer(seen), token: #observer);
  });
  tearDown(() async {
    Lx.clearMiddlewares();
    await source.close();
  });

  void guarded(void Function() body) =>
      runZonedGuarded(body, (error, _) => uncaught.add(error));

  test('the writer still receives an error that is only observed', () {
    source.addListener(() => throw StateError('single'));
    expect(() => source.value++, throwsStateError);
    expect(() => Lx.batch(() => source.value++), throwsStateError);
    expect(seen, [isStateError, isStateError]);
  });

  test('every listener runs and every error is observed once', () {
    final delivered = <int>[];
    source
      ..addListener(() => throw StateError('first'))
      ..addListener(() => throw ArgumentError('second'))
      ..addListener(() => delivered.add(source.value));
    guarded(() => expect(() => source.value++, throwsStateError));
    expect(delivered, [1]);
    expect(seen, [isStateError, isArgumentError]);
    expect(uncaught, [isArgumentError]);
  });

  test('an error that unwinds through nested writes is observed once', () {
    final derived = 0.lx;
    derived.addListener(() => throw StateError('nested'));
    source.addListener(() => derived.value++);
    expect(() => source.value++, throwsStateError);
    expect(seen, hasLength(1));
  });

  test('a middleware that handles errors still keeps them from the writer', () {
    final handled = <Object>[];
    Lx.addMiddleware(_Handler(handled));
    source
      ..addListener(() => throw StateError('first'))
      ..addListener(() => throw ArgumentError('second'));
    source.value++;
    expect(handled, [isStateError, isArgumentError]);
    expect(seen, handled);
  });
}
