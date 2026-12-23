import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

class _Resource {
  bool active = false;
  final release = Completer<void>();
  bool closed = false;
}

void main() {
  test(
      'resource adapter checks execution before removal and awaits factory cleanup',
      () async {
    LsSpi.installResourceAdapter(
      matches: (value) => value is _Resource,
      check: (value) {
        if (value is _Resource && value.active) throw StateError('active');
      },
      close: (value) async {
        final resource = value as _Resource;
        await resource.release.future;
        resource.closed = true;
      },
    );
    final scope = LevitScope.root()..lazyPut(_Resource.new, isFactory: true);
    final instance = scope.find<_Resource>()..active = true;
    await expectLater(scope.delete<_Resource>(), throwsStateError);
    expect(scope.isRegistered<_Resource>(), isTrue);
    instance.active = false;
    final deleting = scope.delete<_Resource>();
    await Future<void>.delayed(Duration.zero);
    expect(instance.closed, isFalse);
    instance.release.complete();
    expect(await deleting, isTrue);
    expect(instance.closed, isTrue);
    await scope.dispose();
  });

  for (final closing in [false, true]) {
    test(
        'teardown reports rollback failures ${closing ? "after" : "before"} cancellation',
        () async {
      final scope = LevitScope.root();
      final error = StateError('rollback');
      if (closing) scope.requestCancel();
      await LsSpi.trackRollback(scope, Object(), () async => throw error);
      await expectLater(
          scope.dispose(),
          throwsA(isA<LevitDisposalException>().having(
              (failure) => failure.failures.single.error,
              'cause',
              same(error))));
    });
  }
}
