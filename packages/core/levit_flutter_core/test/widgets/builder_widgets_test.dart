import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter_core/levit_flutter_core.dart';

class _Equivalent<T> extends LxVar<T> {
  _Equivalent(super.value);
  @override
  bool operator ==(Object other) => other is _Equivalent;
  @override
  int get hashCode => 1;
}

class _MovableSelector extends StatefulWidget {
  const _MovableSelector({super.key});
  @override
  State<_MovableSelector> createState() => _MovableSelectorState();
}

class _MovableSelectorState extends State<_MovableSelector> {
  String read() => context.levit.find<String>();
  @override
  Widget build(BuildContext context) => LWatch.select<String>(
        read,
        (v) => Text(v, textDirection: TextDirection.ltr),
      );
}

void main() {
  group('LWatch.value, LWatch.select, and LWatch.status contracts', () {
    testWidgets('LWatch.value watches updates and switches replacement sources',
        (
      tester,
    ) async {
      final rx1 = 100.lx;
      final rx2 = 2.lx;
      int buildCount = 0;

      Widget buildWidget(LxVar<int> rx) => Directionality(
            textDirection: TextDirection.ltr,
            child: LWatch.value<int>(
              rx,
              (r) {
                buildCount++;
                return Text('V: $r');
              },
              key: const ValueKey('watch'),
            ),
          );

      await tester.pumpWidget(buildWidget(rx1));
      expect(find.text('V: 100'), findsOneWidget);
      expect(buildCount, 1);

      rx1.value = 200;
      await tester.pump();
      expect(find.text('V: 200'), findsOneWidget);
      expect(buildCount, 2);

      await tester.pumpWidget(buildWidget(rx2));
      expect(find.text('V: 2'), findsOneWidget);

      rx1.value = 999;
      await tester.pump();
      expect(find.text('V: 2'), findsOneWidget);

      rx2.value = 3;
      await tester.pump();
      expect(find.text('V: 3'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(rx1.hasListener, isFalse);
      expect(rx2.hasListener, isFalse);
      await rx1.dispose();
      await rx2.dispose();
    });

    for (final status in [false, true]) {
      testWidgets(
          'LWatch.${status ? 'status' : 'value'} switches equal sources by identity and releases them on unmount',
          (tester) async {
        final first = _Equivalent<LxStatus<int>>(const LxSuccess(1));
        final next = _Equivalent<LxStatus<int>>(const LxSuccess(1));
        addTearDown(first.dispose);
        addTearDown(next.dispose);
        Widget watch(LxVar<LxStatus<int>> source, String label) {
          Widget render(int? value) =>
              Text('$label:$value', textDirection: TextDirection.ltr);
          return status
              ? LWatch.status<int>(source, onSuccess: render)
              : LWatch.value(source, (v) => render(v.valueOrNull));
        }

        await tester.pumpWidget(watch(first, 'first'));
        expect(first.hasListener, isTrue);
        await tester.pumpWidget(watch(next, 'next'));
        expect(first.hasListener, isFalse);
        expect(next.hasListener, isTrue);
        expect(find.text('next:1'), findsOneWidget);
        next.value = const LxSuccess(2);
        await tester.pump();
        expect(find.text('next:2'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(first.hasListener, isFalse);
        expect(next.hasListener, isFalse);
        expect(next.isDisposed, isFalse);
      });
    }

    testWidgets(
        'LWatch.select computes, updates, switches builder, and disposes', (
      tester,
    ) async {
      final count = 2.lx;
      expect(count.hasListener, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: LWatch.select<int>(
            () => count.value * 2,
            (value) => Text('Value: $value'),
          ),
        ),
      );
      expect(find.text('Value: 4'), findsOneWidget);
      expect(count.hasListener, isTrue);

      count.value = 3;
      await tester.pump();
      expect(find.text('Value: 6'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: LWatch.select<int>(
            () => count.value * 3,
            (value) => Text('Value: $value'),
          ),
        ),
      );
      expect(find.text('Value: 9'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      expect(count.hasListener, isFalse);
      await count.dispose();
    });

    testWidgets('moving a stable selector reads the new scope', (tester) async {
      final selector = _MovableSelector(key: GlobalKey());
      Widget view(bool left) => Row(
            textDirection: TextDirection.ltr,
            children: [
              LScope.put<String>(
                () => 'A',
                child: left ? selector : const SizedBox(),
              ),
              LScope.put<String>(
                () => 'B',
                child: left ? const SizedBox() : selector,
              ),
            ],
          );
      await tester.pumpWidget(view(true));
      await tester.pumpWidget(view(false));
      final element = tester.element(find.byType(Text));
      expect(element.levit.find<String>(), 'B');
      expect(find.text('B'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'LWatch.status renders transitions, replacement source, and safe sensitive fallback',
        (
      tester,
    ) async {
      final status = LxVar<LxStatus<String>>(LxWaiting());
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch.status<String>(
            status,
            onSuccess: (data) => Text('Success: $data'),
            onWaiting: (_) => const Text('Waiting'),
            onError: (s) => Text('Error: ${s.error}'),
          ),
        ),
      );
      expect(find.text('Waiting'), findsOneWidget);

      status.value = const LxSuccess('Done');
      await tester.pump();
      expect(find.text('Success: Done'), findsOneWidget);

      status.value = LxError('Fail', null);
      await tester.pump();
      expect(find.text('Error: Fail'), findsOneWidget);

      final status2 = LxVar<LxStatus<String>>(const LxSuccess('New'));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch.status<String>(
            status2,
            onSuccess: (data) => Text('Success: $data'),
          ),
        ),
      );
      expect(find.text('Success: New'), findsOneWidget);

      final sensitive = LxVar<LxStatus<int>>(
        LxError<int>(StateError('SYNTHETIC_DETAIL')),
        isSensitive: true,
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LWatch.status<int>(
            sensitive,
            onSuccess: (_) => const SizedBox(),
          ),
        ),
      );
      expect(find.textContaining('SYNTHETIC_DETAIL'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('SYNTHETIC_DETAIL')), findsNothing);
      expect(find.text('Unable to load data.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await status.dispose();
      await status2.dispose();
      await sensitive.dispose();
    });

    testWidgets('status builder retains null during refresh and failure', (
      tester,
    ) async {
      final next = Completer<String?>();
      final handle = LxFuture<String?>(Future.value(null));
      await handle.wait;
      await tester.pumpWidget(
        MaterialApp(
          home: LWatch.status<String?>(
            handle,
            onSuccess: (value) => Text('success:$value'),
            onWaiting: (status) =>
                Text('waiting:${status.hasLastValue}:${status.lastValue}'),
            onError: (status) => Text(
              'error:${status.hasLastValue}:${status.lastValue}:${status.error}',
            ),
          ),
        ),
      );
      expect(find.text('success:null'), findsOneWidget);

      handle.restart(next.future);
      await tester.pump();
      expect(find.text('waiting:true:null'), findsOneWidget);

      final failed = expectLater(handle.wait, throwsStateError);
      next.completeError(StateError('offline'));
      await failed;
      await tester.pump();
      expect(find.textContaining('error:true:null'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await handle.dispose();
    });

    testWidgets('query switch cannot render an obsolete completion', (
      tester,
    ) async {
      final a = Completer<int>();
      final b = Completer<int>();
      final futures = {
        'a': LxFuture<int>(a.future),
        'b': LxFuture<int>(b.future),
      };
      final selected = 'a'.lx;
      await tester.pumpWidget(
        MaterialApp(
          home: LWatch(
            () => LWatch.status<int>(
              futures[selected.value]!,
              onSuccess: (value) => Text('$value'),
              onWaiting: (_) => const Text('waiting'),
            ),
          ),
        ),
      );
      selected.value = 'b';
      await tester.pump();
      b.complete(2);
      await futures['b']!.wait;
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      a.complete(1);
      await futures['a']!.wait;
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await selected.dispose();
      for (final item in futures.values) {
        await item.dispose();
      }
    });
  });
}
