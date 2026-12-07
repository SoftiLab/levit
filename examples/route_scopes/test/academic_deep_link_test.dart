import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:levit_example_route_scopes/academic_deep_link.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() {
  testWidgets(
      'cold link survives sign-in and refresh preserves local selection',
      (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue =
        '/workspace?period=fall%20%26%20winter';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    await tester.pumpWidget(const AcademicApp());
    await tester.pumpAndSettle();
    final signIn = tester.element(find.text('Sign in'));
    final router = GoRouter.of(signIn);
    expect(signIn.levit.isRegistered<Workspace>(), isFalse);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    final page = tester.element(find.text('Period: fall & winter'));
    expect(GoRouter.of(page), same(router));
    final workspace = page.levit.find<Workspace>();
    workspace.selectPeriod('local');
    router.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Period: local'), findsOneWidget);

    router.go('/workspace?period=spring');
    await tester.pumpAndSettle();
    final next = tester.element(find.text('Period: spring'));
    expect(next.levit.find<Workspace>(), same(workspace));
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(workspace.isClosed, isTrue);
    expect(GoRouter.of(tester.element(find.text('Sign in'))), same(router));

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    final reopened = tester.element(find.text('Period: spring'));
    expect(reopened.levit.find<Workspace>(), isNot(same(workspace)));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
