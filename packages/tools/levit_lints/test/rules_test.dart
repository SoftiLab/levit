import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:levit_lints/src/rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AvoidLateLxWorkerTest);
    defineReflectiveTests(AvoidPlainLxStatusFieldsTest);
    defineReflectiveTests(AvoidPreconstructedLevitPutTest);
    defineReflectiveTests(MustCallSuperLevitLifecycleTest);
    defineReflectiveTests(UnownedLevitResourceTest);
  });
}

const _ownerStub = '''
abstract class LevitController {
  T own<T>(T resource) => resource;
  void onInit() {}
  void onBeforeClose() {}
  void onClose() {}
}
''';

const _stateOwnerStub = '''
class Widget {}
class StatefulWidget extends Widget {}
class Panel extends StatefulWidget {}
abstract class State<W extends StatefulWidget> {}
class AnimationController {}
class LxReactive<T> {}
class LxComputed<T> extends LxReactive<T> {}
class LxWorker<T> extends LxReactive<T> {}
extension ReactiveExtension<T> on T {
  LxReactive<T> get lx => LxReactive<T>();
}
mixin LevitStateMixin<W extends StatefulWidget> on State<W> {
  T own<T>(T resource) => resource;
  LxComputed<T> lxComputed<T>(T Function() compute) => LxComputed<T>();
}
''';

@reflectiveTest
class AvoidPlainLxStatusFieldsTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidPlainLxStatusFields();
    super.setUp();
  }

  Future<void> test_mutableAndSnapshot() async {
    final source =
        '''
$_ownerStub
class LxStatus<T> {}
class AsyncSource {
  LxStatus<int> get status => LxStatus<int>();
}

class Controller extends LevitController {
  LxStatus<int> mutable = LxStatus<int>();
  final source = AsyncSource();
  late final snapshot = source.status;
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('mutable ='), 'mutable'.length),
      lint(source.indexOf('snapshot ='), 'snapshot'.length),
    ]);
  }

  Future<void> test_reactiveOrLiveReadIsAllowed() async {
    await assertNoDiagnostics('''
$_ownerStub
class LxStatus<T> {}
class LxReactive<T> {
  final T value;
  LxReactive(this.value);
}
class AsyncSource {
  LxStatus<int> get status => LxStatus<int>();
}

class Controller extends LevitController {
  final LxStatus<int> initial = LxStatus<int>();
  final reactive = LxReactive<LxStatus<int>>(LxStatus<int>());
  final source = AsyncSource();
  LxStatus<int> get status => source.status;
}
''');
  }

  Future<void> test_unrelatedClassIsIgnored() async {
    await assertNoDiagnostics('''
class LxStatus<T> {}
class Plain {
  LxStatus<int> mutable = LxStatus<int>();
}
''');
  }
}

@reflectiveTest
class AvoidPreconstructedLevitPutTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidPreconstructedLevitPut();
    super.setUp();
  }

  Future<void> test_existingOwner() async {
    final source =
        '''
$_ownerStub
class Levit {
  static T put<T>(T Function() builder) => builder();
}
class Controller extends LevitController {}

void register() {
  final controller = Controller();
  Levit.put(() => controller);
}
''';

    await assertDiagnostics(source, [
      lint(source.lastIndexOf('controller);'), 'controller'.length),
    ]);
  }

  Future<void> test_existingOwnerReturnedFromBlock() async {
    final source =
        '''
$_ownerStub
class Levit {
  static T put<T>(T Function() builder) => builder();
}
class Controller extends LevitController {}

void register() {
  final controller = Controller();
  Levit.put(() {
    return controller;
  });
}
''';

    await assertDiagnostics(source, [
      lint(source.lastIndexOf('controller;'), 'controller'.length),
    ]);
  }

  Future<void> test_inlineConstructionAndFactoryCallAreAllowed() async {
    await assertNoDiagnostics('''
$_ownerStub
class Levit {
  static T put<T>(T Function() builder) => builder();
}
class Controller extends LevitController {}
Controller makeController() => Controller();

void register() {
  Levit.put(() => Controller());
  Levit.put(() => makeController());
}
''');
  }
}

@reflectiveTest
class MustCallSuperLevitLifecycleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MustCallSuperLevitLifecycle();
    super.setUp();
  }

  Future<void> test_missingBothSuperCalls() async {
    final source =
        '''
$_ownerStub
class Controller extends LevitController {
  @override
  void onInit() {}

  @override
  void onClose() {
    final cleanup = true;
  }
}
''';

    await assertDiagnostics(source, [
      lint(
        source.indexOf('onInit()', source.indexOf('class Controller')),
        'onInit'.length,
      ),
      lint(
        source.indexOf('onClose() {', source.indexOf('class Controller')),
        'onClose'.length,
      ),
    ]);
  }

  Future<void> test_missingBeforeCloseSuperCall() async {
    final source =
        '''
$_ownerStub
class Controller extends LevitController {
  @override
  void onBeforeClose() {}
}
''';
    await assertDiagnostics(source, [
      lint(
        source.indexOf('onBeforeClose()', source.indexOf('class Controller')),
        'onBeforeClose'.length,
      ),
    ]);
  }

  Future<void> test_abstractLifecycleDeclarationMayOmitSuperCall() async {
    await assertNoDiagnostics('''
$_ownerStub
abstract class Controller extends LevitController {
  @override
  void onBeforeClose();
}
''');
  }

  Future<void> test_superCallsInBlockAndExpressionBodies() async {
    await assertNoDiagnostics('''
$_ownerStub
class Controller extends LevitController {
  @override
  void onInit() {
    helper();
    super.onInit();
  }

  @override
  void onClose() => super.onClose();

  @override
  void onBeforeClose() => super.onBeforeClose();

  void helper() {}
}
''');
  }

  Future<void> test_unrelatedLifecycleMethodsAreIgnored() async {
    await assertNoDiagnostics('''
class Plain {
  void onInit() {}
  void onBeforeClose() {}
  void onClose() {}
}
''');
  }
}

@reflectiveTest
class UnownedLevitResourceTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = UnownedLevitResource();
    super.setUp();
  }

  Future<void> test_discardedSubscriptionAndTimer() async {
    final source =
        '''
import 'dart:async';
$_ownerStub
class Controller extends LevitController {
  void start(Stream<int> values) {
    (values.listen((_) {}));
    Timer(Duration.zero, () {});
  }
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('values.listen'), 'values.listen((_) {})'.length),
      lint(
        source.indexOf('Timer(Duration'),
        'Timer(Duration.zero, () {})'.length,
      ),
    ]);
  }

  Future<void> test_ownedResourcesAreAllowed() async {
    await assertNoDiagnostics('''
import 'dart:async';
$_ownerStub
class Controller extends LevitController {
  StreamSubscription<int>? _sub;

  void start(Stream<int> values) {
    own(values.listen((_) {}));
    own(Timer(Duration.zero, () {}));
    _sub = own(values.listen((_) {}));
  }
}
''');
  }

  Future<void> test_lazyReactiveMustBeExplicitlyOwned() async {
    final source = '''
abstract class LevitController {
  T own<T>(T resource) => resource;
  LxComputed<T> lxComputed<T>(T Function() compute) => LxComputed<T>();
  LxAsyncComputed<T> lxAsyncComputed<T>(Future<T> Function() compute) =>
      LxAsyncComputed<T>();
  LxStream<T> lxStream<T>() => LxStream<T>();
  LxFuture<T> lxFuture<T>() => LxFuture<T>();
  LevitAsyncMap<K, T> lxAsyncMap<K, T>() => LevitAsyncMap<K, T>();
  LevitValueListenable<T> lxValueListenable<T>() => LevitValueListenable<T>();
}
class LxReactive<T> {}
class LxComputed<T> extends LxReactive<T> {}
class LxAsyncComputed<T> extends LxReactive<T> {}
class LxStream<T> extends LxReactive<T> {}
class LxFuture<T> extends LxReactive<T> {}
class LxWorker<T> extends LxReactive<T> {}
class LevitAsyncMap<K, T> {}
class LevitValueListenable<T> {}
extension ReactiveExtension<T> on T {
  LxReactive<T> get lx => LxReactive<T>();
}
class Controller extends LevitController {
  late final state = 0.lx;
  late final rawMap = LevitAsyncMap<String, int>();
  late final rawListenable = LevitValueListenable<int>();
  late final lazyWorker = LxWorker<int>();
  late final owned = own(1.lx);
  late final derived = lxComputed(() => 2);
  late final asyncDerived = lxAsyncComputed(() async => 3);
  late final events = lxStream<int>();
  late final loaded = lxFuture<int>();
  late final queries = lxAsyncMap<String, int>();
  late final listenable = lxValueListenable<int>();
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('state ='), 'state'.length),
      lint(source.indexOf('rawMap ='), 'rawMap'.length),
      lint(source.indexOf('rawListenable ='), 'rawListenable'.length),
    ]);
  }

  Future<void> test_flagsUnownedFieldsAndTimersInLevitStateMixinStates() async {
    const source =
        '''
import 'dart:async';
$_stateOwnerStub
class _PanelState extends State<Panel> with LevitStateMixin {
  final eager = 0.lx;
  late final lazy = 1.lx;
  final worker = LxWorker<int>();
  late final owned = own(2.lx);
  late final derived = lxComputed(() => 3);
  final animation = AnimationController();

  void start() {
    Timer(Duration.zero, () {});
    own(Timer(Duration.zero, () {}));
  }
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('eager ='), 'eager'.length),
      lint(source.indexOf('lazy ='), 'lazy'.length),
      lint(source.indexOf('worker ='), 'worker'.length),
      lint(
        source.indexOf('Timer(Duration.zero, () {});'),
        'Timer(Duration.zero, () {})'.length,
      ),
    ]);
  }

  Future<void> test_ignoresStatesWithoutLevitStateMixin() async {
    await assertNoDiagnostics('''
import 'dart:async';
$_stateOwnerStub
class _PlainState extends State<Panel> {
  final eager = 0.lx;
  late final lazy = 1.lx;

  void start() {
    Timer(Duration.zero, () {});
  }
}
''');
  }

  Future<void> test_borrowedFieldsStayWithTheirOriginalOwner() async {
    const source =
        '''
$_stateOwnerStub
class Controller {
  final count = 0.lx;
}
class Page extends StatefulWidget {
  final controller = Controller();
}
extension NullableExtension<T> on T {
  LxReactive<T?> get lxNullable => LxReactive<T?>();
}
final shared = Controller();
final sharedCount = shared.count;
class PageState extends State<Page> with LevitStateMixin {
  late Page widget;
  late final first = widget.controller.count;
  final second = shared.count;
  final third = sharedCount;
  final fourth = (shared.count)..hashCode;
  final created = 0.lxNullable;
}
''';
    await assertDiagnostics(source, [
      lint(source.indexOf('created ='), 'created'.length),
    ]);
  }

  Future<void> test_nonOwnerIsIgnored() async {
    await assertNoDiagnostics('''
import 'dart:async';
class Plain {
  void start(Stream<int> values) {
    values.listen((_) {});
    Timer(Duration.zero, () {});
  }
}
''');
  }
}

@reflectiveTest
class AvoidLateLxWorkerTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidLateLxWorker();
    super.setUp();
  }

  Future<void> test_flagsLateInitializedWorkers() async {
    final source =
        '''
$_ownerStub
class LxWorker<T> {
  LxWorker();
  static LxWorker<T> debounce<T>() => LxWorker<T>();
}
class Controller extends LevitController {
  late final watcher = LxWorker<int>();
  late final ownedWatcher = own(LxWorker.debounce<int>());
  late final LxWorker<int> assignedInInit;

  @override
  void onInit() {
    super.onInit();
    assignedInInit = LxWorker<int>();
  }
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('watcher ='), 'watcher'.length),
      lint(source.indexOf('ownedWatcher ='), 'ownedWatcher'.length),
    ]);
  }

  Future<void> test_allowsNonLateAndNonOwnerFields() async {
    await assertNoDiagnostics('''
$_ownerStub
class LxWorker<T> {}
class Controller extends LevitController {
  final eagerWorker = LxWorker<int>();
  static late final shared = LxWorker<int>();
}
class Plain {
  late final watcher = LxWorker<int>();
}
''');
  }
}

// ignore_for_file: non_constant_identifier_names
