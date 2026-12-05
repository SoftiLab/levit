// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:levit_flutter/levit_flutter.dart';

void main() => runApp(const AcademicApp());

class Session extends LevitController {
  final signedIn = false.lx;
  late final refresh = own(signedIn.asValueListenable());

  void signIn() => signedIn.value = true;
  void signOut() => signedIn.value = false;
}

class Workspace extends LevitController {
  final period = 'current'.lx;

  void selectPeriod(String requested) => period.value = requested;
}

class AcademicApp extends StatelessWidget {
  const AcademicApp({super.key});

  @override
  Widget build(BuildContext context) => LScope.put(
        Session.new,
        child: Builder(
          builder: (context) => _RouterApp(context.levit.find<Session>()),
        ),
      );
}

class _RouterApp extends StatefulWidget {
  const _RouterApp(this.session);
  final Session session;

  @override
  State<_RouterApp> createState() => _RouterAppState();
}

class _RouterAppState extends State<_RouterApp> {
  late final router = GoRouter(
    // Fallback when the platform has no deep link.
    initialLocation: '/workspace?period=fall',
    refreshListenable: widget.session.refresh,
    redirect: (_, state) {
      // Only app state exists on cold start. Carry the period across sign-in
      // using fixed local destinations and URI encoding.
      final destination =
          widget.session.refresh.value ? '/workspace' : '/sign-in';
      if (state.uri.path == destination) return null;
      final period = state.uri.queryParameters['period'];
      return Uri(
        path: destination,
        queryParameters: period == null ? null : {'period': period},
      ).toString();
    },
    routes: [
      GoRoute(
        path: '/sign-in',
        builder: (_, state) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: widget.session.signIn,
              child: const Text('Sign in'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/workspace',
        builder: (_, state) {
          final period = state.uri.queryParameters['period'] ?? 'current';
          return LScope.put(
            Workspace.new,
            child: _PeriodPage(key: ValueKey(period), requested: period),
          );
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      MaterialApp.router(routerConfig: router);

  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }
}

class _PeriodPage extends StatefulWidget {
  const _PeriodPage({super.key, required this.requested});
  final String requested;

  @override
  State<_PeriodPage> createState() => _PeriodPageState();
}

class _PeriodPageState extends State<_PeriodPage> {
  Workspace? _appliedTo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The page key changes with the period. Rebuilds of the same page
    // must preserve any subsequent selection made inside the workspace.
    final workspace = context.levit.find<Workspace>();
    if (identical(workspace, _appliedTo)) return;
    _appliedTo = workspace;
    workspace.selectPeriod(widget.requested);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(
          children: [
            LWatch(() => Text('Period: ${_appliedTo!.period()}')),
            FilledButton(
              onPressed: context.levit.find<Session>().signOut,
              child: const Text('Sign out'),
            ),
          ],
        ),
      );
}
