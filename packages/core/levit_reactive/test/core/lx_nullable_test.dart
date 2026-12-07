import 'package:levit_reactive/levit_reactive.dart';
import 'package:test/test.dart';

class TestRejectMiddleware extends LevitReactiveMiddleware {
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {};
  @override
  LevitReactiveOnBatch? get onBatch =>
      (next, change) => () => throw StateError('Batch rejected');
}

class TestSimpleMiddleware extends LevitReactiveMiddleware {
  final List<LevitReactiveChange> changes = [];
  @override
  LevitReactiveOnSet? get onSet => (next, reactive, change) => (value) {
        next(value);
        changes.add(change);
      };
}

void main() {
  test('a nullable seed can start empty and accept a typed value', () async {
    String? initial;
    final value = initial.lxVarNullable();
    expect(value.name, isNull);
    expect(value.isSensitive, isFalse);
    expect(value.value, isNull);
    value.value = 'ready';
    expect(value.value, 'ready');
    await value.close();
  });

  test('LxNullable setNull', () {
    final name = 'test'.lxNullable;
    expect(name.value, equals('test'));
    name.value = null;
    expect(name.value, isNull);
  });
}
