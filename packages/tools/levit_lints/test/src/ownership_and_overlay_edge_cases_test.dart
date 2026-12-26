// ignore_for_file: non_constant_identifier_names
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:levit_lints/src/rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AliasedAndNamedArgPreconstructedPutTest);
    defineReflectiveTests(ChainedOwnershipAndCascadeResourceTest);
    defineReflectiveTests(PartFileAndLocalCaptureOverlayTest);
  });
}

@reflectiveTest
class AliasedAndNamedArgPreconstructedPutTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidPreconstructedLevitPut();
    newPackage('levit_dart_core').addFile('lib/levit_dart_core.dart', '''
abstract class LevitController {}
class Levit {
  static T put<T>(T Function() builder, {String? tag}) => builder();
}
''');
    super.setUp();
  }

  Future<void> test_flagsAliasedPutAndNamedArgumentOrderAndParentheses() async {
    final source = '''
import 'package:levit_dart_core/levit_dart_core.dart' as lv;

class MyController extends lv.LevitController {}

void register() {
  final c = MyController();
  lv.Levit.put(tag: 'a', () => (c));
}
''';
    await assertDiagnostics(source, [lint(source.lastIndexOf('c));'), 1)]);
  }
}

@reflectiveTest
class ChainedOwnershipAndCascadeResourceTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = UnownedLevitResource();
    super.setUp();
  }

  Future<void> test_allowsChainedOwnedMetadataCascadesAndCustomTimer() async {
    await assertNoDiagnostics('''
import 'dart:async' as async_lib;

class Timer {
  Timer();
}

abstract class LevitController {
  T own<T>(T resource) => resource;
  LxReactive<T> lxComputed<T>(T Function() compute) => LxReactive<T>();
}

class LxReactive<T> {
  LxReactive<T> named(String name) => this;
  LxReactive<T> ownedBy(String ownerId) => this;
}

class _SubHolder {
  _SubHolder(this.sub);
  final async_lib.StreamSubscription<int> sub;
}

class Controller extends LevitController {
  late final a = own(LxReactive<int>()).named('a').ownedBy('owner');
  late final b = lxComputed(() => 1)..named('b');

  void run(
    async_lib.Stream<int> s,
    async_lib.StreamSubscription<int> existing,
    _SubHolder holder,
  ) {
    own(s.listen((_) {}))..onError((_) {});
    existing..pause();
    holder.sub..pause();
    (holder).sub..pause();
    Timer();
  }
}
''');
  }

  Future<void> test_flagsLateUnownedLevitDisposable() async {
    final source = '''
abstract class LevitDisposable {
  void dispose();
}

abstract class LevitController {
  T own<T>(T resource) => resource;
}

class Resource implements LevitDisposable {
  @override
  void dispose() {}
}

class Controller extends LevitController {
  late final rawDisposable = Resource();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('rawDisposable ='), 'rawDisposable'.length),
    ]);
  }
}

@reflectiveTest
class PartFileAndLocalCaptureOverlayTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidUnscopedOverlay();
    newPackage('flutter').addFile('lib/widgets.dart', '''
class Widget { const Widget(); }
class StatelessWidget extends Widget { const StatelessWidget(); }
class BuildContext {}
class Text extends Widget { const Text(String data); }
''');
    newPackage('flutter').addFile('lib/material.dart', '''
export 'widgets.dart';
import 'widgets.dart';

Future<T?> showDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
}) async => null;
''');
    newPackage('levit_flutter').addFile('lib/levit_flutter.dart', '''
import 'package:flutter/widgets.dart';

class LScope extends Widget {
  static Widget capture(BuildContext context, {required Widget child}) => child;
}
''');
    super.setUp();
  }

  Future<void> test_allowsLocalCapturedVariableReturnedFromBuilder() async {
    await assertNoDiagnostics('''
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class MyWidget extends StatelessWidget {
  void open(BuildContext context) {
    final child = LScope.capture(context, child: const Text('ok'));
    showDialog<void>(
      context: context,
      builder: (_) => child,
    );
  }
}
''');
  }

  Future<void> test_flagsUnscopedDialogInPartFileInheritingLevitImport() async {
    newFile('$testPackageLibPath/parent.dart', '''
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

part 'test.dart';
''');
    final source = '''
part of 'parent.dart';

class PartWidget extends StatelessWidget {
  void open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => const Text('missing capture'),
    );
  }
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('showDialog'),
        source.indexOf(');') - source.indexOf('showDialog') + 1,
      ),
    ]);
  }
}
