import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';

part 'async_rules.dart';
part 'flutter_rules.dart';

/// Flags mutable plain `LxStatus` fields and retained `.status` snapshots on
/// Levit resource owners (`avoid_plain_lx_status_fields`).
///
/// Storing a raw `LxStatus` in a mutable field or capturing `.status` from an
/// `LxFuture`/`LxStream` into an instance field disconnects UI watchers from
/// reactive updates. Instead, store an `LxAsync`/`LxVar<LxStatus<T>>` or expose
/// a getter that reads the live `.status` on demand.
///
/// **Bad:**
/// ```dart
/// class UserController extends LevitController {
///   LxStatus<User> userStatus = LxIdle();
///   late final LxStatus<User> cached = userAsync.status;
/// }
/// ```
///
/// **Good:**
/// ```dart
/// class UserController extends LevitController {
///   final userAsync = LxAsync<User>();
///   LxStatus<User> get userStatus => userAsync.status;
/// }
/// ```
///
/// Only checks non-static fields declared inside `LevitController` subtypes.
/// Suppress with `// ignore: levit_lints/avoid_plain_lx_status_fields`.
///
/// {@category Reactive Rules}
class AvoidPlainLxStatusFields extends AnalysisRule {
  /// Diagnostic code reported for mutable or snapshot `LxStatus` fields.
  static const LintCode code = LintCode(
    'avoid_plain_lx_status_fields',
    'This controller field stores a non-reactive LxStatus snapshot.',
    correctionMessage:
        'Store status in an LxReactive, or expose a getter that reads the '
        'source status on demand.',
  );

  /// Creates the `avoid_plain_lx_status_fields` analysis rule.
  AvoidPlainLxStatusFields()
    : super(
        name: 'avoid_plain_lx_status_fields',
        description:
            'Avoid stale or mutable plain LxStatus fields on resource owners.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addFieldDeclaration(this, _StatusFieldVisitor(this));
  }
}

class _StatusFieldVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _StatusFieldVisitor(this.rule);

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (node.isStatic || !_isInsideResourceOwner(node)) return;

    for (final variable in node.fields.variables) {
      final initializer = variable.initializer;
      final type = variable.declaredFragment?.element.type;
      if (!_isTypeNamed(type, 'LxStatus')) continue;

      final mutable = !node.fields.isFinal && !node.fields.isConst;
      final snapshot = initializer != null && _endsInStatusRead(initializer);
      if (mutable || snapshot) rule.reportAtToken(variable.name);
    }
  }
}

/// Flags `Levit.put(() => existingOwner)` registrations that return an already
/// constructed resource owner (`avoid_preconstructed_levit_put`).
///
/// Constructing a `LevitController` outside the `Levit.put` builder prevents
/// auto-linking from capturing reactive fields created in the constructor and
/// risks sharing or re-registering a disposed instance.
///
/// **Bad:**
/// ```dart
/// final controller = CounterController();
/// Levit.put(() => controller);
/// ```
///
/// **Good:**
/// ```dart
/// Levit.put(() => CounterController());
/// ```
///
/// This local rule inspects `Levit.put` calls whose zero-argument builder
/// directly returns an identifier or property of a `LevitController` subtype.
/// Suppress with `// ignore: levit_lints/avoid_preconstructed_levit_put`.
///
/// {@category Lifecycle Rules}
class AvoidPreconstructedLevitPut extends AnalysisRule {
  /// Diagnostic code reported for `Levit.put` builders returning an existing
  /// resource owner.
  static const LintCode code = LintCode(
    'avoid_preconstructed_levit_put',
    'Levit.put received a closure that returns a preconstructed owner.',
    correctionMessage:
        'Construct the controller or resource inside the Levit.put callback.',
  );

  /// Creates the `avoid_preconstructed_levit_put` analysis rule.
  AvoidPreconstructedLevitPut()
    : super(
        name: 'avoid_preconstructed_levit_put',
        description:
            'Keep construction inside Levit.put so auto-linking can capture '
            'the complete lifecycle.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _PreconstructedPutVisitor(this));
  }
}

class _PreconstructedPutVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _PreconstructedPutVisitor(this.rule);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'put') return;
    final enclosingName = node.methodName.element?.enclosingElement?.name;
    if (enclosingName != 'Levit' && node.target?.toSource() != 'Levit') {
      return;
    }
    final firstPositional = _firstPositionalArgument(node.argumentList);
    if (firstPositional is! FunctionExpression ||
        firstPositional.parameters?.parameters.isNotEmpty == true) {
      return;
    }

    final rawReturned = _singleReturnedExpression(firstPositional.body);
    if (rawReturned == null) return;
    final returned = _unwrapParentheses(rawReturned);
    if (returned is! SimpleIdentifier &&
        returned is! PrefixedIdentifier &&
        returned is! PropertyAccess) {
      return;
    }
    if (!_isResourceOwnerType(returned.staticType)) return;
    rule.reportAtNode(returned);
  }
}

/// Flags Levit `put` registrations whose type argument was inferred as `void`
/// (`avoid_void_levit_put`).
///
/// `put<S>` returns `S`. In an arrow-bodied `void` or `FutureOr<void>`
/// callback, such as `LScope.async` / `LRouteScope.async` `configure` or a
/// custom `void` helper, Dart infers `S` from the `void` return context. The
/// instance is then registered under `void`: analysis passes, but every lookup
/// of the real type fails at runtime.
///
/// **Bad:**
/// ```dart
/// LScope.async(
///   configure: (scope) async => scope.put(CounterController.new),
///   child: const CounterPage(),
/// )
/// ```
///
/// **Good:**
/// ```dart
/// LScope.async(
///   configure: (scope) async {
///     scope.put(CounterController.new);
///   },
///   child: const CounterPage(),
/// )
/// ```
///
/// A block body (`(scope) { scope.put(CounterController.new); }`) also infers
/// the controller type. Calls with an explicit type argument, results that are
/// assigned or returned with a non-`void` type, and `put` methods outside Levit
/// packages are not reported.
/// Suppress with `// ignore: levit_lints/avoid_void_levit_put`.
///
/// {@category Lifecycle Rules}
class AvoidVoidLevitPut extends AnalysisRule {
  /// Diagnostic code reported for a `put` registered under `void`.
  static const LintCode code = LintCode(
    'avoid_void_levit_put',
    'This registration uses the type void, inferred from the callback\'s void '
        'context.',
    correctionMessage:
        'Add an explicit type argument, as in put<CounterController>(...), or '
        'use a block body.',
  );

  /// Creates the `avoid_void_levit_put` analysis rule.
  AvoidVoidLevitPut()
    : super(
        name: 'avoid_void_levit_put',
        description:
            'Avoid Levit put calls that register an instance under void.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _VoidPutVisitor(this));
  }
}

class _VoidPutVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _VoidPutVisitor(this.rule);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'put' || node.typeArguments != null) return;
    if (!_isLevitMember(node)) return;
    final inferred = node.typeArgumentTypes;
    if (inferred == null ||
        inferred.length != 1 ||
        inferred.single is! VoidType) {
      return;
    }
    final builder = _firstPositionalArgument(node.argumentList);
    if (builder == null || !_buildsValue(_unwrapParentheses(builder))) return;
    rule.reportAtNode(node.methodName);
  }

  /// Whether [builder] produces a non-`void` value, even though the
  /// registration inferred `void`.
  static bool _buildsValue(Expression builder) {
    if (builder is FunctionExpression) {
      // The literal itself is typed from the void context, so check what its
      // body actually returns.
      final returned = _singleReturnedExpression(builder.body);
      final type = returned?.staticType;
      return type != null && type is! VoidType && !type.isDartCoreNull;
    }
    final type = builder.staticType;
    return type is FunctionType &&
        type.returnType is! VoidType &&
        !type.returnType.isDartCoreNull;
  }
}

/// Requires `onInit`, `onBeforeClose`, and `onClose` overrides on Levit
/// resource owners to delegate to `super` (`must_call_super_levit_lifecycle`).
///
/// Omitting the superclass lifecycle call skips automatic disposal of owned
/// reactives, subscriptions, timers, and mixin resources.
///
/// **Bad:**
/// ```dart
/// class SessionController extends LevitController {
///   @override
///   Future<void> onClose() async {
///     await flushLogs();
///   }
/// }
/// ```
///
/// **Good:**
/// ```dart
/// class SessionController extends LevitController {
///   @override
///   Future<void> onClose() async {
///     await flushLogs();
///     await super.onClose();
///   }
/// }
/// ```
///
/// **Behavior & limits:** Applies to `LevitController` subtypes (excluding
/// `LevitController` itself) and skips static or abstract overrides. This is a
/// local AST check that verifies a matching `super.<hook>()` call exists in the
/// method body; it does not prove that every control-flow branch reaches it.
/// Suppress with `// ignore: levit_lints/must_call_super_levit_lifecycle`.
///
/// {@category Lifecycle Rules}
class MustCallSuperLevitLifecycle extends AnalysisRule {
  /// Diagnostic code reported when an owner lifecycle override omits its
  /// matching `super` call.
  static const LintCode code = LintCode(
    'must_call_super_levit_lifecycle',
    'This Levit lifecycle override does not call its super implementation.',
    correctionMessage:
        'Delegate to super.onInit(), super.onBeforeClose(), and super.onClose() as appropriate.',
  );

  /// Creates the `must_call_super_levit_lifecycle` analysis rule.
  MustCallSuperLevitLifecycle()
    : super(
        name: 'must_call_super_levit_lifecycle',
        description:
            'Preserve controller and mixin ownership cleanup across '
            'lifecycle overrides.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodDeclaration(this, _LifecycleSuperVisitor(this));
  }
}

class _LifecycleSuperVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _LifecycleSuperVisitor(this.rule);

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final name = node.name.lexeme;
    if (name != 'onInit' && name != 'onBeforeClose' && name != 'onClose') {
      return;
    }
    final owner = _enclosingInterfaceElement(node);
    if (owner?.name == 'LevitController') return;
    // Avoid deprecated isAbstract (analyzer 14+) and missing isComplete (analyzer 12).
    if (node.isStatic ||
        node.body is EmptyFunctionBody ||
        !_isInsideResourceOwner(node)) {
      return;
    }

    final visitor = _SuperLifecycleCallVisitor(name);
    node.body.accept(visitor);
    if (!visitor.found) rule.reportAtToken(node.name);
  }
}

class _SuperLifecycleCallVisitor extends RecursiveAstVisitor<void> {
  final String lifecycleName;
  bool found = false;

  _SuperLifecycleCallVisitor(this.lifecycleName);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target is SuperExpression &&
        node.methodName.name == lifecycleName) {
      found = true;
      return;
    }
    super.visitMethodInvocation(node);
  }
}

/// Flags `late` `LxWorker` fields with an inline initializer on Levit resource
/// owners (`avoid_late_lx_worker`).
///
/// Dart evaluates a `late` field's initializer only when that field is first
/// read. Because side-effect workers are rarely read after declaration, a
/// `late final worker = LxWorker(...)` field silently never starts observing
/// its source. Create `LxWorker` instances in `onInit()` instead, where default
/// auto-linking owns and closes them automatically.
///
/// **Bad:**
/// ```dart
/// class SyncController extends LevitController {
///   final query = ''.lx;
///   late final watcher = LxWorker(query, (_) => reload());
/// }
/// ```
///
/// **Good:**
/// ```dart
/// class SyncController extends LevitController {
///   final query = ''.lx;
///
///   @override
///   void onInit() {
///     super.onInit();
///     LxWorker(query, (_) => reload());
///   }
/// }
/// ```
///
/// Uninitialized `late final LxWorker<T> watcher;` fields assigned inside
/// `onInit()` are allowed. Suppress with
/// `// ignore: levit_lints/avoid_late_lx_worker`.
///
/// {@category Reactive Rules}
class AvoidLateLxWorker extends AnalysisRule {
  /// Diagnostic code reported for `late` `LxWorker` fields with an initializer.
  static const LintCode code = LintCode(
    'avoid_late_lx_worker',
    'A late LxWorker field with an initializer does not start until it is read.',
    correctionMessage:
        'Create the LxWorker inside onInit() instead so it starts immediately '
        'and is owned by the controller.',
  );

  /// Creates the `avoid_late_lx_worker` analysis rule.
  AvoidLateLxWorker()
    : super(
        name: 'avoid_late_lx_worker',
        description:
            'Prevent lazy late LxWorker fields that never start observing.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addFieldDeclaration(this, _LateWorkerFieldVisitor(this));
  }
}

class _LateWorkerFieldVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _LateWorkerFieldVisitor(this.rule);

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (node.isStatic ||
        node.fields.lateKeyword == null ||
        !_isInsideResourceOwner(node)) {
      return;
    }
    for (final variable in node.fields.variables) {
      if (variable.initializer == null) continue;
      final type = variable.declaredFragment?.element.type;
      if (_isTypeNamed(type, 'LxWorker')) {
        rule.reportAtToken(variable.name);
      }
    }
  }
}

/// Flags unowned subscriptions, timers, and `late` reactive/disposable fields
/// inside Levit resource owners (`unowned_levit_resource`).
///
/// Reports two resource-leak patterns inside `LevitController` subtypes and
/// Flutter `State` classes that apply `LevitStateMixin`:
/// 1. Statement-level discarded `StreamSubscription` or `Timer` expressions not
///    wrapped in `own(...)`.
/// 2. Non-static `late` fields initialized with an `LxReactive`/`LxBase`,
///    `LevitDisposable`, `LxAsyncMap`, or `LevitValueListenable` expression
///    outside `own(...)` or an `lx*` shorthand (`lxComputed`,
///    `lxAsyncComputed`, `lxStream`, `lxFuture`, `lxAsyncMap`,
///    `lxValueListenable`), since lazy initialization runs after constructor
///    auto-linking finishes. In a `LevitStateMixin` state, non-`late` fields
///    and `LxWorker` fields are reported too: a `State` is never created
///    inside an auto-link capture zone, so nothing owns them implicitly.
///
/// **Behavior & limits:** Local AST check inside `LevitController` subtypes
/// and `LevitStateMixin` states. In controllers, `late` `LxWorker` fields are
/// handled by [AvoidLateLxWorker]. Cascade statements targeting an existing
/// identifier/property are ignored. Flutter controllers (`AnimationController`,
/// `TextEditingController`) are not checked, since states commonly dispose
/// them manually in `dispose`. References to existing fields and variables
/// are borrowed. The allocating extension getters `.lx` and `.lxNullable`
/// still require ownership.
///
/// **Bad:**
/// ```dart
/// class FeedController extends LevitController {
///   late final items = <String>[].lx;
///
///   @override
///   void onInit() {
///     super.onInit();
///     Timer.periodic(const Duration(seconds: 5), (_) => refresh());
///   }
/// }
/// ```
///
/// **Good:**
/// ```dart
/// class FeedController extends LevitController {
///   late final items = own(<String>[].lx);
///   late final count = lxComputed(() => items.length);
///
///   @override
///   void onInit() {
///     super.onInit();
///     own(Timer.periodic(const Duration(seconds: 5), (_) => refresh()));
///   }
/// }
/// ```
///
/// Suppress with `// ignore: levit_lints/unowned_levit_resource`.
///
/// {@category Lifecycle Rules}
class UnownedLevitResource extends AnalysisRule {
  /// Diagnostic code reported for discarded subscriptions/timers and unowned
  /// `late` reactive/disposable fields.
  static const LintCode code = LintCode(
    'unowned_levit_resource',
    'This lifecycle resource is not owned by its Levit resource owner.',
    correctionMessage:
        'Use an lx* shorthand or wrap the resource in own(...), or return/store '
        'it behind an explicit lifecycle contract.',
  );

  /// Creates the `unowned_levit_resource` analysis rule.
  UnownedLevitResource()
    : super(
        name: 'unowned_levit_resource',
        description:
            'Prevent discarded subscriptions, timers, and lazy reactive '
            'fields from escaping owner disposal.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _UnownedResourceVisitor(this);
    registry
      ..addExpressionStatement(this, visitor)
      ..addFieldDeclaration(this, visitor);
  }
}

class _UnownedResourceVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _UnownedResourceVisitor(this.rule);

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    if (!_isInsideResourceOwner(node) && !_isInsideStateResourceOwner(node)) {
      return;
    }
    final expression = _unwrapParentheses(node.expression);
    if (expression is AssignmentExpression || _isOwnedExpression(expression)) {
      return;
    }
    if (expression is CascadeExpression) {
      final target = _unwrapParentheses(expression.target);
      if (target is SimpleIdentifier ||
          target is PrefixedIdentifier ||
          target is PropertyAccess) {
        return;
      }
    }
    final type = expression.staticType;
    if (_isDartAsyncTypeNamed(type, 'StreamSubscription') ||
        _isDartAsyncTypeNamed(type, 'Timer')) {
      rule.reportAtNode(expression);
    }
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (node.isStatic) return;
    // A State is never created inside an auto-link capture zone, so every
    // new resource needs explicit ownership, late or not. LxWorker fields
    // are included because AvoidLateLxWorker only covers controllers.
    final inState = _isInsideStateResourceOwner(node);
    if (!inState &&
        (node.fields.lateKeyword == null || !_isInsideResourceOwner(node))) {
      return;
    }
    for (final variable in node.fields.variables) {
      final initializer = variable.initializer;
      if (initializer == null || _isOwnedExpression(initializer)) {
        continue;
      }
      final type = initializer.staticType;
      if ((!inState && _isTypeNamed(type, 'LxWorker')) ||
          !_isLateOwnedResourceType(type)) {
        continue;
      }
      final source = _resourceSource(initializer);
      if (_isBorrowedReference(source)) continue;
      rule.reportAtToken(variable.name);
    }
  }
}

bool _isBorrowedReference(Expression source) {
  final identifier = switch (source) {
    PropertyAccess(:final propertyName) => propertyName,
    PrefixedIdentifier(:final identifier) => identifier,
    SimpleIdentifier() => source,
    _ => null,
  };
  if (identifier == null) return false;
  return !((identifier.name == 'lx' || identifier.name == 'lxNullable') &&
      identifier.element?.enclosingElement is ExtensionElement);
}

Expression? _firstPositionalArgument(ArgumentList arguments) {
  for (final Object argument in arguments.arguments) {
    if (argument is Expression && argument.beginToken.next?.lexeme != ':') {
      return argument;
    }
  }
  return null;
}

Expression _unwrapParentheses(Expression expression) {
  var current = expression;
  while (current is ParenthesizedExpression) {
    current = current.expression;
  }
  return current;
}

// Follow fluent metadata and cascades back to the original resource.
Expression _resourceSource(Expression expression) {
  var current = _unwrapParentheses(expression);
  while (true) {
    if (current is CascadeExpression) {
      current = _unwrapParentheses(current.target);
      continue;
    }
    if (current is MethodInvocation &&
        const {'named', 'ownedBy'}.contains(current.methodName.name)) {
      final target = current.target;
      if (target != null) {
        current = _unwrapParentheses(target);
        continue;
      }
    }
    return current;
  }
}

bool _isOwnedExpression(Expression expression) {
  final source = _resourceSource(expression);
  return source is MethodInvocation &&
      const {
        'own',
        'lxComputed',
        'lxAsyncComputed',
        'lxStream',
        'lxFuture',
        'lxAsyncMap',
        'lxValueListenable',
      }.contains(source.methodName.name);
}

bool _endsInStatusRead(Expression expression) {
  final current = _unwrapParentheses(expression);
  return switch (current) {
    PropertyAccess(:final propertyName) => propertyName.name == 'status',
    PrefixedIdentifier(:final identifier) => identifier.name == 'status',
    _ => false,
  };
}

Expression? _singleReturnedExpression(FunctionBody body) {
  return switch (body) {
    ExpressionFunctionBody(:final expression) => expression,
    BlockFunctionBody(:final block)
        when block.statements.length == 1 &&
            block.statements.single is ReturnStatement =>
      (block.statements.single as ReturnStatement).expression,
    _ => null,
  };
}

bool _isInsideResourceOwner(AstNode node) {
  final element = _enclosingInterfaceElement(node);
  return element != null && _isResourceOwnerType(element.thisType);
}

InterfaceElement? _enclosingInterfaceElement(AstNode node) {
  AstNode? current = node.parent;
  while (current != null) {
    final element = switch (current) {
      ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
      MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
      _ => null,
    };
    if (element is InterfaceElement) {
      return element;
    }
    current = current.parent;
  }
  return null;
}

bool _isResourceOwnerType(DartType? type) {
  return _isTypeNamed(type, 'LevitController');
}

/// Whether [node] is inside a Flutter `State` that applies `LevitStateMixin`.
/// Kept separate from [_isInsideResourceOwner] so controller-only rules
/// (lifecycle `super` calls, preconstructed puts) do not apply to widgets.
bool _isInsideStateResourceOwner(AstNode node) {
  final element = _enclosingInterfaceElement(node);
  return element != null && _isTypeNamed(element.thisType, 'LevitStateMixin');
}

bool _isLateOwnedResourceType(DartType? type) =>
    _isTypeNamed(type, 'LxReactive') ||
    _isTypeNamed(type, 'LxBase') ||
    _isTypeNamed(type, 'LxAsyncMap') ||
    _isTypeNamed(type, 'LevitValueListenable') ||
    _isTypeNamed(type, 'LevitDisposable');

bool _isDartAsyncTypeNamed(DartType? type, String name) {
  if (type is! InterfaceType) return false;
  bool matches(InterfaceType candidate) =>
      candidate.element.name == name &&
      candidate.element.library.uri.toString() == 'dart:async';
  if (matches(type)) return true;
  return type.element.allSupertypes.any(matches);
}

bool _isTypeNamed(DartType? type, String name) {
  if (type is! InterfaceType) return false;
  if (type.element.name == name) return true;
  return type.element.allSupertypes.any((item) => item.element.name == name);
}
