import 'dart:async';

import 'package:levit_scope/levit_scope.dart';
import 'package:levit_scope/spi.dart';
import 'package:test/test.dart';

void main() {
  group('Running in a scope that is already bound', () {
    late LevitScope scope;
    late LevitScope other;
    setUp(() {
      scope = LevitScope.root('bound');
      other = LevitScope.root('other');
    });
    tearDown(() async {
      await scope.dispose();
      await other.dispose();
    });

    test('reuses the zone and stays bound after an await', () async {
      await scope.run(() async {
        final zone = Zone.current;
        await scope.run(() async {
          expect(Zone.current, same(zone));
          await null;
          expect(Ls.currentScope, same(scope));
        });
      });
    });

    test('overrides a synchronous bridge and restores it', () {
      scope.run(() {
        LsSpi.runSyncWithScope(other, () {
          expect(scope.run(() => Ls.currentScope), same(scope));
          expect(() => scope.run(() => throw 'failed'), throwsA('failed'));
          expect(Ls.currentScope, same(other));
        });
      });
    });

    test('returns to the outer scope through a nested one', () {
      scope.run(() {
        other.run(() {
          expect(scope.run(() => Ls.currentScope), same(scope));
          expect(Ls.currentScope, same(other));
        });
      });
    });
  });
}
