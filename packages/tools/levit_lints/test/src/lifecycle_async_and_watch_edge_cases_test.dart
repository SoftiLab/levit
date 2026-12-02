// ignore_for_file: non_constant_identifier_names
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:levit_lints/src/rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(ExternalLifecycleMethodTest);
    defineReflectiveTests(ConditionalSuperLifecycleAwaitTest);
    defineReflectiveTests(AdditionalAsyncCleanupFutureTest);
    defineReflectiveTests(MultiStatementRedundantOuterLWatchTest);
  });
}

@reflectiveTest
class ExternalLifecycleMethodTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MustCallSuperLevitLifecycle();
    super.setUp();
  }

  Future<void> test_skipsExternalLifecycleDeclaration() async {
    await assertNoDiagnostics('''
abstract class LevitController {
  void onInit() {}
  Future<void> onClose() async {}
}

class NativeController extends LevitController {
  @override
  external Future<void> onClose();
}
''');
  }
}

@reflectiveTest
class ConditionalSuperLifecycleAwaitTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AwaitLevitLifecycle();
    newPackage('levit_dart_core').addFile('lib/levit_dart_core.dart', '''
import 'dart:async';
class LevitController {
  FutureOr<void> onInit() {}
  Future<void> onBeforeClose() async {}
  Future<void> onClose() async {}
}
''');
    super.setUp();
  }

  Future<void> test_allowsReturnedOrAwaitedConditionalSuperLifecycle() async {
    await assertNoDiagnostics('''
import 'dart:async';
import 'package:levit_dart_core/levit_dart_core.dart';

class Owner extends LevitController {
  final bool ready = true;

  @override
  Future<void> onBeforeClose() {
    return ready ? super.onBeforeClose() : Future<void>.value();
  }

  @override
  Future<void> onClose() async {
    await (ready ? Future<void>.value() : super.onClose());
  }
}

class ArrowOwner extends LevitController {
  final bool ready = true;

  @override
  Future<void> onClose() => ready ? super.onClose() : Future<void>.value();
}
''');
  }

  Future<void> test_flagsDiscardedConditionalSuperLifecycleStatement() async {
    const source = '''
import 'dart:async';
import 'package:levit_dart_core/levit_dart_core.dart';

class Owner extends LevitController {
  final bool ready = true;

  @override
  Future<void> onClose() async {
    ready ? super.onClose() : Future<void>.value();
  }
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('super.onClose()'), 'super.onClose()'.length),
    ]);
  }
}

@reflectiveTest
class AdditionalAsyncCleanupFutureTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = DiscardedLevitFuture();
    newPackage('levit_scope').addFile('lib/levit_scope.dart', '''
import 'dart:async';
abstract class LevitDisposable {
  FutureOr<void> dispose();
}
abstract class LevitDrainable {
  Future<void> drain();
}
''');
    newPackage('levit_reactive').addFile('lib/levit_reactive.dart', '''
class LxVar<T> {
  Future<void> unbind() async {}
  Future<void> drain() async {}
}
''');
    newPackage('levit_dart').addFile('lib/utilities.dart', '''
class LevitTaskEngine {
  Future<void> dispose() async {}
  Future<void> drain() async {}
}
class LevitLoopEngine {
  Future<void> stopService(String id) async {}
  Future<void> stopAllServices() async {}
  Future<void> dispose() async {}
  Future<void> drain() async {}
}
class LevitLoopService {
  Future<void> stop() async {}
  Future<void> drain() async {}
}
''');
    super.setUp();
  }

  Future<void> test_flagsNewlyTrackedDrainUnbindAndAsyncDispose() async {
    const source = '''
import 'package:levit_scope/levit_scope.dart';
import 'package:levit_reactive/levit_reactive.dart';
import 'package:levit_dart/utilities.dart';

void cleanup(
  LevitTaskEngine tasks,
  LevitLoopEngine loops,
  LevitLoopService service,
  LxVar<int> rx,
  LevitDrainable drainable,
  LevitDisposable disposable,
) {
  tasks.drain();
  loops.drain();
  service.drain();
  rx.unbind();
  rx.drain();
  drainable.drain();
  disposable.dispose();
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('tasks.drain()'), 'tasks.drain()'.length),
      lint(source.indexOf('loops.drain()'), 'loops.drain()'.length),
      lint(source.indexOf('service.drain()'), 'service.drain()'.length),
      lint(source.indexOf('rx.unbind()'), 'rx.unbind()'.length),
      lint(source.indexOf('rx.drain()'), 'rx.drain()'.length),
      lint(source.indexOf('drainable.drain()'), 'drainable.drain()'.length),
      lint(
        source.indexOf('disposable.dispose()'),
        'disposable.dispose()'.length,
      ),
    ]);
  }
}

@reflectiveTest
class MultiStatementRedundantOuterLWatchTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidRedundantOuterLWatch();
    newPackage('flutter').addFile('lib/widgets.dart', '''
class Widget { const Widget(); }
class BuildContext {}
class Text extends Widget { const Text(String data); }
''');
    newPackage('levit_flutter_core').addFile('lib/levit_flutter_core.dart', '''
import 'package:flutter/widgets.dart';

class LWatch extends Widget {
  const LWatch(Widget Function() builder);
}

class LView<T> extends Widget {
  const LView({
    Widget Function(BuildContext context, T controller)? builder,
    bool autoWatch = true,
  });
  Widget buildView(BuildContext context, T controller) => const Text('');
}
''');
    super.setUp();
  }

  Future<void>
  test_flagsMultiStatementBuilderAndBuildViewWhenAllReturnsAreLWatch() async {
    const source = '''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class CounterView extends LView<int> {
  const CounterView();

  @override
  Widget buildView(BuildContext context, int controller) {
    Widget helper() {
      return const Text('nested');
    }
    final makeText = () {
      return helper();
    };
    if (controller == 0) {
      return LWatch(() => makeText());
    }
    return LWatch(() => const Text('nonzero'));
  }
}

Widget buildWidget() {
  return LView<int>(
    builder: (context, controller) {
      final label = controller.toString();
      return LWatch(() => Text(label));
    },
  );
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('LWatch(() => makeText())'),
        'LWatch(() => makeText())'.length,
      ),
      lint(
        source.indexOf("LWatch(() => const Text('nonzero'))"),
        "LWatch(() => const Text('nonzero'))".length,
      ),
      lint(
        source.indexOf('LWatch(() => Text(label))'),
        'LWatch(() => Text(label))'.length,
      ),
    ]);
  }

  Future<void> test_allowsMixedReturnBranchesAndAbstractBuildView() async {
    await assertNoDiagnostics('''
import 'package:flutter/widgets.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

abstract class BaseView extends LView<int> {
  const BaseView();

  @override
  Widget buildView(BuildContext context, int controller);
}

class MixedView extends LView<int> {
  const MixedView();

  @override
  Widget buildView(BuildContext context, int controller) {
    if (controller == 0) {
      return const Text('empty');
    }
    return LWatch(() => const Text('loaded'));
  }
}
''');
  }
}
