part of 'rules.dart';

/// Flags a top-level `LWatch` returned directly from an `LView`, `LScopedView`,
/// or `LAsyncView` that already has `autoWatch` enabled
/// (`avoid_redundant_outer_lwatch`).
///
/// When `autoWatch` is `true` (the default), `LView`, `LScopedView`, and
/// `LAsyncView` already wrap `buildView` / `builder` in an `LWatch`. Returning
/// another `LWatch` as the root widget duplicates tracking without narrowing
/// rebuild scope.
///
/// **Bad:**
/// ```dart
/// LScopedView<CounterController>.put(
///   () => CounterController(),
///   builder: (context, controller) => LWatch(
///     () => Text('${controller.count()}'),
///   ),
/// );
/// ```
///
/// **Good:**
/// ```dart
/// LScopedView<CounterController>.put(
///   () => CounterController(),
///   builder: (context, controller) => Text('${controller.count()}'),
/// );
/// ```
///
/// **Behavior & limits:** Inspects `builder` callbacks and `buildView`
/// overrides on Levit auto-watch views, reporting only when every direct return
/// expression constructs an `LWatch` and `autoWatch` is not disabled in
/// arguments or constructor super-initializers. Suppress with
/// `// ignore: levit_lints/avoid_redundant_outer_lwatch`.
///
/// {@category Flutter Rules}
class AvoidRedundantOuterLWatch extends AnalysisRule {
  /// Diagnostic code reported when an `autoWatch`-enabled view returns a
  /// root `LWatch`.
  static const LintCode code = LintCode(
    'avoid_redundant_outer_lwatch',
    'This view already watches reactive reads because autoWatch is enabled.',
    correctionMessage:
        'Remove the outer LWatch, or set autoWatch: false and wrap only '
        'narrower subtrees in LWatch.',
  );

  /// Creates the `avoid_redundant_outer_lwatch` analysis rule.
  AvoidRedundantOuterLWatch()
    : super(
        name: code.lowerCaseName,
        description:
            'Avoid wrapping the entire buildView/builder result in an outer '
            'LWatch when autoWatch is enabled.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _RedundantOuterLWatchVisitor(this);
    registry
      ..addInstanceCreationExpression(this, visitor)
      ..addMethodDeclaration(this, visitor);
  }
}

class _RedundantOuterLWatchVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _RedundantOuterLWatchVisitor(this.rule);

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (!_isLevitAutoWatchViewType(node.staticType)) return;
    if (!_isAutoWatchEnabledInArguments(node.argumentList)) return;

    final builder = _namedArgumentValue(node.argumentList, 'builder');
    if (builder is! FunctionExpression) return;
    _reportIfAllReturnsAreLWatch(builder.body);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.isStatic || node.name.lexeme != 'buildView') return;
    final owner = _enclosingInterfaceElement(node);
    if (owner == null || !_isLevitAutoWatchViewType(owner.thisType)) return;
    if (_classDisablesAutoWatch(node)) return;

    _reportIfAllReturnsAreLWatch(node.body);
  }

  void _reportIfAllReturnsAreLWatch(FunctionBody body) {
    final returns = _directReturnedExpressions(body);
    if (returns.isNotEmpty && returns.every(_isLWatchCreation)) {
      for (final returned in returns) {
        rule.reportAtNode(_unwrapParentheses(returned));
      }
    }
  }

  bool _isAutoWatchEnabledInArguments(ArgumentList argumentList) {
    final autoWatch = _namedArgumentValue(argumentList, 'autoWatch');
    if (autoWatch == null) return true;
    final value = _unwrapParentheses(autoWatch);
    return value is BooleanLiteral && value.value;
  }

  bool _classDisablesAutoWatch(MethodDeclaration method) {
    AstNode? current = method.parent;
    while (current != null && current is! ClassDeclaration) {
      current = current.parent;
    }
    if (current is! ClassDeclaration) return false;
    final body = current.body;
    if (body is! BlockClassBody) return false;

    for (final member in body.members) {
      if (member is! ConstructorDeclaration) continue;
      for (final param in member.parameters.parameters) {
        final element = param.declaredFragment?.element;
        if (element is SuperFormalParameterElement &&
            element.name == 'autoWatch') {
          return true;
        }
      }
      for (final init in member.initializers) {
        if (init is SuperConstructorInvocation &&
            !_isAutoWatchEnabledInArguments(init.argumentList)) {
          return true;
        }
      }
    }
    return false;
  }
}

/// Flags raw `showDialog` and `showModalBottomSheet` calls inside Flutter
/// widgets in Levit-importing files when the overlay is not wrapped in
/// `LScope.capture` (`avoid_unscoped_overlay`).
///
/// Imperative overlay routes mount on the navigator above the caller's
/// `LScope`, so `context.levit.find` inside the dialog or sheet loses access
/// to page-local dependencies unless `showLevitDialog`,
/// `showLevitModalBottomSheet`, or `LScope.capture` is used.
///
/// **Bad:**
/// ```dart
/// showDialog<void>(
///   context: context,
///   builder: (context) => const EditDialog(),
/// );
/// ```
///
/// **Good:**
/// ```dart
/// showLevitDialog<void>(
///   context: context,
///   builder: (context) => const EditDialog(),
/// );
/// ```
///
/// **Behavior & limits:** Triggers only inside Flutter `Widget`/`State` classes
/// within libraries importing `levit_flutter` or `levit_flutter_core`. Checks
/// for `LScope.capture` inside the `builder` argument or a local variable
/// directly returned by `builder`; helper functions outside the enclosing block
/// are not traced. Suppress with
/// `// ignore: levit_lints/avoid_unscoped_overlay`.
///
/// {@category Flutter Rules}
class AvoidUnscopedOverlay extends AnalysisRule {
  /// Diagnostic code reported when raw `showDialog` or
  /// `showModalBottomSheet` bypasses Levit scope capture.
  static const LintCode code = LintCode(
    'avoid_unscoped_overlay',
    'Overlay route does not capture the caller Levit scope.',
    correctionMessage:
        'Use showLevitDialog / showLevitModalBottomSheet or wrap the overlay '
        'child with LScope.capture(context, child: ...).',
  );

  /// Creates the `avoid_unscoped_overlay` analysis rule.
  AvoidUnscopedOverlay()
    : super(
        name: code.lowerCaseName,
        description:
            'Prefer scope-preserving overlay helpers or LScope.capture inside '
            'Levit Flutter widgets.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addMethodInvocation(this, _UnscopedOverlayVisitor(this));
  }
}

class _UnscopedOverlayVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _UnscopedOverlayVisitor(this.rule);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (name != 'showDialog' && name != 'showModalBottomSheet') return;

    final element = node.methodName.element;
    final libraryUri = element?.library?.uri.toString();
    if (libraryUri == null || !libraryUri.startsWith('package:flutter/')) {
      return;
    }

    if (!_isInsideFlutterWidgetOrState(node)) return;
    if (!_unitImportsLevitFlutter(node)) return;
    if (_overlayCapturesScope(node)) return;

    rule.reportAtNode(node);
  }

  bool _unitImportsLevitFlutter(AstNode node) {
    final root = node.root;
    if (root is! CompilationUnit) return false;
    for (final directive in root.directives) {
      if (directive is ImportDirective) {
        final uri = directive.uri.stringValue;
        if (uri != null &&
            (uri.startsWith('package:levit_flutter/') ||
                uri.startsWith('package:levit_flutter_core/'))) {
          return true;
        }
      }
    }
    final library = root.declaredFragment?.element;
    if (library != null) {
      for (final fragment in library.fragments) {
        for (final import in fragment.libraryImports) {
          final uri = import.importedLibrary?.uri.toString();
          if (uri != null &&
              (uri.startsWith('package:levit_flutter/') ||
                  uri.startsWith('package:levit_flutter_core/'))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  bool _overlayCapturesScope(MethodInvocation node) {
    final builder = _namedArgumentValue(node.argumentList, 'builder');
    if (builder == null) return false;
    final visitor = _ScopeCaptureCallVisitor();
    builder.accept(visitor);
    if (visitor.found) return true;
    final unwrapped = _unwrapParentheses(builder);
    if (unwrapped is! FunctionExpression) return false;
    final rawReturned = _singleReturnedExpression(unwrapped.body);
    if (rawReturned == null) return false;
    final returned = _unwrapParentheses(rawReturned);
    if (returned is! SimpleIdentifier) return false;
    final targetElement = returned.element;
    if (targetElement == null) return false;
    AstNode? current = node.parent;
    while (current != null) {
      if (current is Block) {
        for (final statement in current.statements) {
          if (statement is VariableDeclarationStatement) {
            for (final variable in statement.variables.variables) {
              if (variable.declaredFragment?.element == targetElement) {
                final init = variable.initializer;
                if (init != null) {
                  final initVisitor = _ScopeCaptureCallVisitor();
                  init.accept(initVisitor);
                  return initVisitor.found;
                }
              }
            }
          }
        }
      }
      current = current.parent;
    }
    return false;
  }
}

class _ScopeCaptureCallVisitor extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'capture' && _isLevitScopeCapture(node)) {
      found = true;
      return;
    }
    super.visitMethodInvocation(node);
  }

  bool _isLevitScopeCapture(MethodInvocation node) {
    final member = node.methodName.element;
    final uri = member?.library?.uri;
    return member?.enclosingElement?.name == 'LScope' &&
        uri != null &&
        uri.scheme == 'package' &&
        uri.pathSegments.isNotEmpty &&
        const {
          'levit_flutter_core',
          'levit_flutter',
        }.contains(uri.pathSegments.first);
  }
}

/// Flags an `LBuilder` or `LStatusBuilder` whose source argument creates a
/// reactive inline (`avoid_inline_reactive_in_builder`).
///
/// `LBuilder` and `LStatusBuilder` borrow their source: they never close it.
/// A reactive created inline in their argument is recreated on every parent
/// rebuild (resetting its value as the builder switches to the new instance)
/// and the previous instance is never closed.
///
/// **Bad:**
/// ```dart
/// LBuilder(false.lx, (expanded) => Text('$expanded'));
/// ```
///
/// **Good:**
/// ```dart
/// // Local to this subtree:
/// LStateBuilder(
///   create: () => false.lx,
///   builder: (context, expanded) => Text('${expanded()}'),
/// );
///
/// // Owned elsewhere:
/// LBuilder(controller.expanded, (expanded) => Text('$expanded'));
/// ```
///
/// **Behavior & limits:** Reports when the first positional argument of a
/// Levit `LBuilder` or `LStatusBuilder` is a constructor call producing an
/// `LxReactive` (`LxVar(...)`, `LxComputed(...)`) or a Levit extension that
/// creates one (`.lx`, `.lxVar(...)`), including through `.named(...)` /
/// `.sensitive()` chains and cascades. Reactives returned by other method
/// calls or read from variables and fields are not traced. Suppress with
/// `// ignore: levit_lints/avoid_inline_reactive_in_builder`.
///
/// {@category Flutter Rules}
class AvoidInlineReactiveInBuilder extends AnalysisRule {
  /// Diagnostic code reported when a borrowing builder observes a reactive
  /// created inline in its argument.
  static const LintCode code = LintCode(
    'avoid_inline_reactive_in_builder',
    'This builder borrows a reactive created inline; it is recreated on '
        'every parent rebuild and never closed.',
    correctionMessage:
        'Use LStateBuilder for state local to this subtree, or create the '
        'reactive in an owner (a controller or a State with LevitStateMixin) '
        'and pass that field.',
  );

  /// Creates the `avoid_inline_reactive_in_builder` analysis rule.
  AvoidInlineReactiveInBuilder()
    : super(
        name: code.lowerCaseName,
        description:
            'Avoid creating the observed reactive inline in LBuilder or '
            'LStatusBuilder arguments.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addInstanceCreationExpression(
      this,
      _InlineReactiveInBuilderVisitor(this),
    );
  }
}

class _InlineReactiveInBuilderVisitor extends SimpleAstVisitor<void> {
  final AnalysisRule rule;

  _InlineReactiveInBuilderVisitor(this.rule);

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (!_isLevitFlutterTypeNamed(node.staticType, const {
      'LBuilder',
      'LStatusBuilder',
    })) {
      return;
    }
    final source = _firstPositionalArgument(node.argumentList);
    if (source != null && _createsReactiveInline(source)) {
      rule.reportAtNode(source);
    }
  }
}

bool _isLevitFlutterTypeNamed(DartType? type, Set<String> names) {
  if (type is! InterfaceType) return false;
  final uri = type.element.library.uri;
  return names.contains(type.element.name) &&
      uri.scheme == 'package' &&
      uri.pathSegments.isNotEmpty &&
      const {
        'levit_flutter_core',
        'levit_flutter',
      }.contains(uri.pathSegments.first);
}

bool _createsReactiveInline(Expression expression) {
  final current = _resourceSource(expression);
  if (!_isTypeNamed(current.staticType, 'LxReactive')) return false;
  if (current is InstanceCreationExpression) return true;
  final element = switch (current) {
    PropertyAccess(:final propertyName) => propertyName.element,
    PrefixedIdentifier(:final identifier) => identifier.element,
    MethodInvocation(:final methodName) => methodName.element,
    _ => null,
  };
  if (element == null || element.enclosingElement is! ExtensionElement) {
    return false;
  }
  final uri = element.library?.uri;
  return uri != null &&
      uri.scheme == 'package' &&
      uri.pathSegments.isNotEmpty &&
      uri.pathSegments.first.startsWith('levit');
}

// Analyzer 12 wraps the label in a node. Analyzer 13+ exposes it as a token.
// Both expose the value as a direct expression child after the colon.
Expression? _namedArgumentValue(ArgumentList arguments, String name) {
  for (final argument in arguments.arguments) {
    final first = argument.beginToken;
    if (first.lexeme == name && first.next?.lexeme == ':') {
      return argument.childEntities.whereType<Expression>().firstOrNull;
    }
  }
  return null;
}

bool _isInsideFlutterWidgetOrState(AstNode node) {
  final owner = _enclosingInterfaceElement(node);
  if (owner == null) return false;
  return [owner.thisType, ...owner.allSupertypes].any(
    (type) =>
        const {'Widget', 'State'}.contains(type.element.name) &&
        type.element.library.uri.toString().startsWith('package:flutter/'),
  );
}

bool _isLevitAutoWatchViewType(DartType? type) {
  if (type is! InterfaceType) return false;
  for (final candidate in [type, ...type.element.allSupertypes]) {
    final uri = candidate.element.library.uri;
    if (uri.scheme == 'package' &&
        uri.pathSegments.isNotEmpty &&
        const {
          'levit_flutter_core',
          'levit_flutter',
        }.contains(uri.pathSegments.first) &&
        const {
          'LView',
          'LScopedView',
          'LAsyncView',
        }.contains(candidate.element.name)) {
      return true;
    }
  }
  return false;
}

bool _isLWatchCreation(Expression expression) {
  final unwrapped = _unwrapParentheses(expression);
  if (unwrapped is! InstanceCreationExpression) return false;
  final type = unwrapped.staticType;
  if (type is! InterfaceType) return false;
  final uri = type.element.library.uri;
  return type.element.name == 'LWatch' &&
      uri.scheme == 'package' &&
      uri.pathSegments.isNotEmpty &&
      const {
        'levit_flutter_core',
        'levit_flutter',
      }.contains(uri.pathSegments.first);
}

List<Expression> _directReturnedExpressions(FunctionBody body) {
  if (body is ExpressionFunctionBody) return [body.expression];
  if (body is! BlockFunctionBody) return const [];
  final collector = _DirectReturnCollector();
  body.block.accept(collector);
  return collector.expressions;
}

class _DirectReturnCollector extends RecursiveAstVisitor<void> {
  final List<Expression> expressions = [];

  @override
  void visitReturnStatement(ReturnStatement node) {
    final expression = node.expression;
    if (expression != null) {
      expressions.add(expression);
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // Do not descend into nested closures or callbacks.
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    // Do not descend into nested local functions.
  }
}
