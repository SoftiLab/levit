// ignore_for_file: non_constant_identifier_names
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:levit_lints/src/rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(RedundantOuterLWatchTest);
    defineReflectiveTests(UnscopedOverlayTest);
    defineReflectiveTests(InlineReactiveInBuilderTest);
  });
}

mixin FlutterRuleFixtures on AnalysisRuleTest {
  void installFlutterApis() {
    newPackage('flutter').addFile('lib/widgets.dart', '''
class Widget { const Widget(); }
class StatelessWidget extends Widget { const StatelessWidget(); }
class State<T extends Widget> {}
class BuildContext {}
class Text extends Widget { const Text(String data); }
class Scaffold extends Widget { const Scaffold({Widget? body}); }
''');
    newPackage('flutter').addFile('lib/material.dart', '''
export 'widgets.dart';
import 'widgets.dart';

Future<T?> showDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
}) async => null;

Future<T?> showModalBottomSheet<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
}) async => null;
''');
    newPackage('levit_reactive').addFile('lib/levit_reactive.dart', '''
abstract class LxReactive {}
abstract class LxReadable<T> implements LxReactive {
  T get value;
}
class LxVar<T> implements LxReadable<T> {
  LxVar(this.value);
  @override
  T value;
}
class LxComputed<T> implements LxReadable<T> {
  LxComputed(T Function() compute);
  @override
  T get value => throw UnimplementedError();
}
class LxStatus<T> {}
extension LxExtension<T> on T {
  LxVar<T> get lx => LxVar<T>(this);
  LxVar<T> lxVar({String? name}) => LxVar<T>(this);
}
extension LxNamingExtension<R extends LxReactive> on R {
  R named(String name) => this;
  R sensitive() => this;
}
''');
    newPackage('levit_flutter_core').addFile('lib/levit_flutter_core.dart', '''
export 'package:levit_reactive/levit_reactive.dart';
import 'package:flutter/widgets.dart';
import 'package:levit_reactive/levit_reactive.dart';

class LBuilder<T> extends Widget {
  const LBuilder(LxReadable<T> x, Widget Function(T value) builder);
}

class LStatusBuilder<T> extends Widget {
  const LStatusBuilder(
    LxReadable<LxStatus<T>> source, {
    Widget Function(T value)? onSuccess,
  });
}

class LStateBuilder<S> extends Widget {
  const LStateBuilder({
    required S Function() create,
    required Widget Function(BuildContext context, S state) builder,
  });
}

class LWatch extends Widget {
  const LWatch(Widget Function() builder);
}

class LScope extends Widget {
  const LScope({required Widget child});
  static Widget capture(BuildContext context, {required Widget child}) => child;
}

class LView<T> extends Widget {
  const LView({
    Widget Function(BuildContext context, T controller)? builder,
    bool autoWatch = true,
  });
  Widget buildView(BuildContext context, T controller) => const Text('');
}

class LScopedView<T> extends LView<T> {
  const LScopedView({
    super.builder,
    super.autoWatch = true,
  });
  factory LScopedView.put(
    T Function() create, {
    required Widget Function(BuildContext context, T controller) builder,
    bool autoWatch = true,
  }) => LScopedView<T>(builder: builder, autoWatch: autoWatch);
}

class LAsyncView<T> extends Widget {
  const LAsyncView({
    Widget Function(BuildContext context, T controller)? builder,
    bool autoWatch = true,
  });
  Widget buildView(BuildContext context, T controller) => const Text('');
}
''');
    newPackage('levit_flutter').addFile('lib/levit_flutter.dart', '''
export 'package:levit_flutter_core/levit_flutter_core.dart';
import 'package:flutter/widgets.dart';

Future<T?> showLevitDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
}) async => null;

Future<T?> showLevitModalBottomSheet<T>({
  required BuildContext context,
  required Widget Function(BuildContext) builder,
}) async => null;
''');
  }
}

@reflectiveTest
class RedundantOuterLWatchTest extends AnalysisRuleTest
    with FlutterRuleFixtures {
  @override
  void setUp() {
    rule = AvoidRedundantOuterLWatch();
    installFlutterApis();
    super.setUp();
  }

  Future<void> test_flagsOuterLWatchInBuilderAndSubclass() async {
    const source = '''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

Widget buildInline() {
  return LScopedView<int>.put(
    () => 1,
    builder: (context, value) => LWatch(() => const Text('x')),
  );
}

class BadView extends LView<int> {
  const BadView();

  @override
  Widget buildView(BuildContext context, int controller) {
    return LWatch(() => const Text('y'));
  }
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf("LWatch(() => const Text('x'))"),
        "LWatch(() => const Text('x'))".length,
      ),
      lint(
        source.indexOf("LWatch(() => const Text('y'))"),
        "LWatch(() => const Text('y'))".length,
      ),
    ]);
  }

  Future<void> test_allowsAutoWatchFalseAndNestedLWatch() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

Widget buildNested() {
  return LScopedView<int>.put(
    () => 1,
    builder: (context, value) => Scaffold(
      body: LWatch(() => const Text('nested')),
    ),
  );
}

Widget buildManual() {
  return LView<int>(
    autoWatch: false,
    builder: (context, value) => LWatch(() => const Text('manual')),
  );
}

class ManualView extends LView<int> {
  const ManualView() : super(autoWatch: false);

  @override
  Widget buildView(BuildContext context, int controller) {
    return LWatch(() => const Text('manual subclass'));
  }
}

class DynamicView extends LView<int> {
  const DynamicView({super.autoWatch});

  @override
  Widget buildView(BuildContext context, int controller) {
    return LWatch(() => const Text('dynamic'));
  }
}
''');
  }
}

@reflectiveTest
class UnscopedOverlayTest extends AnalysisRuleTest with FlutterRuleFixtures {
  @override
  void setUp() {
    rule = AvoidUnscopedOverlay();
    installFlutterApis();
    super.setUp();
  }

  Future<void> test_flagsRawDialogAndBottomSheetInLevitWidgets() async {
    const source = '''
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class Page extends LView<int> {
  const Page();

  void open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => const Text('dialog'),
    );
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => const Text('sheet'),
    );
  }
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('showDialog<void>'),
        "showDialog<void>(\n      context: context,\n      builder: (ctx) => const Text('dialog'),\n    )"
            .length,
      ),
      lint(
        source.indexOf('showModalBottomSheet<void>'),
        "showModalBottomSheet<void>(\n      context: context,\n      builder: (ctx) => const Text('sheet'),\n    )"
            .length,
      ),
    ]);
  }

  Future<void> test_allowsLevitHelpersCapturedScopeAndNonLevitFiles() async {
    await assertNoDiagnostics('''
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

class Page extends StatelessWidget {
  Widget wrap(Widget child) => child;

  void open(BuildContext context) {
    showLevitDialog<void>(
      context: context,
      builder: (ctx) => const Text('dialog'),
    );
    showLevitModalBottomSheet<void>(
      context: context,
      builder: (ctx) => const Text('sheet'),
    );
    showDialog<void>(
      context: context,
      builder: (ctx) =>
          wrap(LScope.capture(context, child: const Text('captured'))),
    );
  }
}
''');
  }

  Future<void> test_ignoresFilesWithoutLevitFlutterImport() async {
    await assertNoDiagnostics('''
import 'package:flutter/material.dart';

class PlainPage extends StatelessWidget {
  void open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => const Text('plain'),
    );
  }
}
''');
  }
}

@reflectiveTest
class InlineReactiveInBuilderTest extends AnalysisRuleTest
    with FlutterRuleFixtures {
  @override
  void setUp() {
    rule = AvoidInlineReactiveInBuilder();
    installFlutterApis();
    super.setUp();
  }

  Future<void> test_flagsReactivesCreatedInlineInBuilderSources() async {
    const source = '''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

Widget extension() => LBuilder(false.lx, (v) => const Text('a'));
Widget constructor() => LBuilder(LxVar(0), (v) => const Text('b'));
Widget named() => LBuilder(0.lx.named('n'), (v) => const Text('c'));
Widget method() => LBuilder(1.lxVar(), (v) => const Text('d'));
Widget computed() => LBuilder(LxComputed(() => 2), (v) => const Text('e'));
Widget cascade() => LBuilder(3.lx..named('x'), (v) => const Text('f'));
Widget status() => LStatusBuilder(LxStatus<int>().lx);
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('false.lx'), 'false.lx'.length),
      lint(source.indexOf('LxVar(0)'), 'LxVar(0)'.length),
      lint(source.indexOf("0.lx.named('n')"), "0.lx.named('n')".length),
      lint(source.indexOf('1.lxVar()'), '1.lxVar()'.length),
      lint(source.indexOf('LxComputed(() => 2)'), 'LxComputed(() => 2)'.length),
      lint(source.indexOf("3.lx..named('x')"), "3.lx..named('x')".length),
      lint(source.indexOf('LxStatus<int>().lx'), 'LxStatus<int>().lx'.length),
    ]);
  }

  Future<void> test_allowsBorrowedSourcesAndLStateBuilder() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';

class Controller {
  final expanded = false.lx;
  LxVar<int> makeCount() => 0.lx;
}

final shared = 0.lx;

Widget field(Controller controller) =>
    LBuilder(controller.expanded, (v) => const Text('a'));
Widget variable() => LBuilder(shared, (v) => const Text('b'));
Widget local() => LStateBuilder(
      create: () => false.lx,
      builder: (context, expanded) => const Text('c'),
    );
Widget helper(Controller c) => LBuilder(c.makeCount(), (v) => const Text('d'));
''');
  }
}
