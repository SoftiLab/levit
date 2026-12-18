// ignore_for_file: non_constant_identifier_names
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:levit_lints/src/rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(VoidLevitPutRegistrationTest);
  });
}

const _prelude = '''
import 'package:levit_scope/levit_scope.dart';
class CounterController {}
abstract class Service {}
class ServiceImpl implements Service {}
void configure(void Function(LevitScope scope) callback) {}
''';

@reflectiveTest
class VoidLevitPutRegistrationTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidVoidLevitPut();
    newPackage('levit_scope').addFile('lib/levit_scope.dart', '''
class LevitScope {
  S put<S>(S Function() builder, {Object? tag}) => builder();
}
''');
    super.setUp();
  }

  Future<void> test_flagsTearOffAndClosureInVoidArrowCallback() async {
    const source =
        '''
$_prelude
void register() {
  configure((scope) => scope.put(CounterController.new));
  configure((scope) => scope.put(() => CounterController()));
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('put(CounterController.new)'), 'put'.length),
      lint(source.indexOf('put(() => CounterController())'), 'put'.length),
    ]);
  }

  Future<void> test_flagsVoidArrowOverrideBody() async {
    const source =
        '''
$_prelude
abstract class View {
  void onConfigureScope(LevitScope scope);
}
class CounterView extends View {
  @override
  void onConfigureScope(LevitScope scope) =>
      scope.put(CounterController.new);
}
''';

    await assertDiagnostics(source, [
      lint(source.indexOf('put(CounterController.new)'), 'put'.length),
    ]);
  }

  Future<void> test_allowsTypedBlockAssignedAndInterfaceRegistrations() async {
    await assertNoDiagnostics('''
$_prelude
void register(LevitScope root) {
  configure((scope) => scope.put<CounterController>(CounterController.new));
  configure((scope) {
    scope.put(CounterController.new);
  });
  configure((scope) => scope.put<Service>(ServiceImpl.new));
  final counter = root.put(CounterController.new);
  counter.hashCode;
}
''');
  }

  Future<void> test_ignoresPutMethodsOutsideLevit() async {
    await assertNoDiagnostics('''
class Registry {
  S put<S>(S Function() builder) => builder();
}
class CounterController {}
void configure(void Function(Registry registry) callback) {}
void register() {
  configure((registry) => registry.put(CounterController.new));
}
''');
  }
}
