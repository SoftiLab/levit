import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

Widget _host(Widget child) =>
    Directionality(textDirection: TextDirection.ltr, child: child);

// Asynchronous cleanup cannot be awaited once the fake clock has stopped.
void _closeAfterTest(LxReactive source) =>
    addTearDown(() => unawaited(source.dispose()));

String _label(LxStatus<Object?> status) => switch (status) {
      LxError(:final error) => 'error $error',
      LxSuccess(:final value) => 'value $value',
      LxWaiting() => 'waiting',
      LxIdle() => 'idle',
    };

class _FailingListenerHook extends LevitReactiveMiddleware {
  @override
  void Function(LxReactive, LxListenerContext?)? get startedListening =>
      (_, __) => throw 'hook failed';
}

void main() {
  group('LWatch shows a change made by its own subscription', () {
    testWidgets('a stream that fails to start shows its error', (tester) async {
      final source = LxStream<int>.defer(() => throw 'denied');
      _closeAfterTest(source);

      await tester.pumpWidget(_host(LWatch(() => Text(_label(source.value)))));

      expect(find.text('error denied'), findsOneWidget);
    });

    testWidgets('an async computed that fails at once shows its error',
        (tester) async {
      final source = LxComputed.async<int>(() => throw 'bad config');
      _closeAfterTest(source);

      await tester.pumpWidget(_host(LWatch(() => Text(_label(source.value)))));

      expect(find.text('error bad config'), findsOneWidget);
    });

    testWidgets('an initial value gives way to the waiting state it starts',
        (tester) async {
      final gate = Completer<int>();
      final source = LxComputed.async<int>(() => gate.future, initial: 1);
      _closeAfterTest(source);

      await tester.pumpWidget(_host(LWatch(() => Text(_label(source.value)))));
      expect(find.text('waiting'), findsOneWidget);

      gate.complete(2);
      await tester.pump();
      await tester.pump();
      expect(find.text('value 2'), findsOneWidget);
    });

    testWidgets('a source first read after another one failed is followed',
        (tester) async {
      final first = LxStream<int>.defer(() => throw 'first');
      final second = LxStream<int>.defer(() => throw 'second');
      _closeAfterTest(first);
      _closeAfterTest(second);

      await tester.pumpWidget(_host(LWatch(() => Text(
          first.value is LxError ? _label(second.value) : 'not started'))));

      expect(find.text('error second'), findsOneWidget);
    });

    testWidgets('a source that starts quietly is built once', (tester) async {
      final source = LxStream<int>.defer(() => const Stream.empty());
      _closeAfterTest(source);
      var builds = 0;

      await tester.pumpWidget(_host(LWatch(() {
        builds++;
        return Text(_label(source.value));
      })));

      expect(builds, 1);
    });

    testWidgets('a builder that recreates a failing source still finishes',
        (tester) async {
      final created = <LxStream<int>>[];

      await tester.pumpWidget(_host(LWatch(() {
        final source = LxStream<int>.defer(() => throw 'denied');
        created.add(source);
        _closeAfterTest(source);
        return Text(_label(source.value));
      })));
      final builds = created.length;
      await tester.pumpAndSettle();

      expect(builds, lessThanOrEqualTo(4));
      expect(created, hasLength(builds));
    });
  });

  group('LWatch recovers from a failed builder', () {
    testWidgets('a value that repairs the first build is shown',
        (tester) async {
      final user = LxVar<String?>(null);
      _closeAfterTest(user);

      await tester.pumpWidget(_host(LWatch(() => Text(user.value!))));
      expect(tester.takeException(), isA<TypeError>());

      user.value = 'ada';
      await tester.pump();
      expect(find.text('ada'), findsOneWidget);
    });

    testWidgets('subscriptions made before the failure are kept',
        (tester) async {
      final fail = false.lx;
      final other = 0.lx;
      final late = 0.lx;
      for (final source in [fail, other, late]) {
        _closeAfterTest(source);
      }

      await tester.pumpWidget(_host(LWatch(() {
        if (fail.value) {
          late();
          throw StateError('failed');
        }
        return Text('other ${other.value}');
      })));

      fail.value = true;
      await tester.pump();
      expect(tester.takeException(), isStateError);
      expect(fail.hasListener, isTrue);
      expect(other.hasListener, isTrue);
      expect(late.hasListener, isTrue);

      fail.value = false;
      other.value = 7;
      await tester.pump();
      expect(find.text('other 7'), findsOneWidget);
      expect(late.hasListener, isFalse);
    });

    testWidgets('a single source is kept when a later read fails',
        (tester) async {
      final showDetails = false.lx;
      final details = LxVar<String?>(null);
      _closeAfterTest(showDetails);
      _closeAfterTest(details);

      await tester.pumpWidget(_host(
          LWatch(() => Text(showDetails.value ? details.value! : 'summary'))));

      showDetails.value = true;
      await tester.pump();
      expect(tester.takeException(), isA<TypeError>());

      details.value = 'ready';
      await tester.pump();
      expect(find.text('ready'), findsOneWidget);

      showDetails.value = false;
      await tester.pump();
      expect(find.text('summary'), findsOneWidget);
    });

    testWidgets('unmounting a failed watch releases its subscriptions',
        (tester) async {
      final user = LxVar<String?>(null);
      _closeAfterTest(user);

      await tester.pumpWidget(_host(LWatch(() => Text(user.value!))));
      expect(tester.takeException(), isA<TypeError>());
      expect(user.hasListener, isTrue);

      await tester.pumpWidget(const SizedBox());
      expect(user.hasListener, isFalse);
    });

    testWidgets('a failure to subscribe does not replace the builder error',
        (tester) async {
      final user = LxVar<String?>(null);
      _closeAfterTest(user);
      final hook = _FailingListenerHook();
      Levit.addStateMiddleware(hook);
      final previousHandler = FlutterError.onError;
      final errors = <Object>[];
      FlutterError.onError = (details) => errors.add(details.exception);

      try {
        await tester.pumpWidget(_host(LWatch(() => Text(user.value!))));
      } finally {
        FlutterError.onError = previousHandler;
        Levit.removeStateMiddleware(hook);
      }

      expect(errors, ['hook failed', isA<TypeError>()]);
      await tester.pumpWidget(const SizedBox());
      expect(user.hasListener, isFalse);
    });
  });
}
