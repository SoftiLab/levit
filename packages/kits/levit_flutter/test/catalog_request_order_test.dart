import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_flutter/levit_testing.dart';

import '../example/lib/catalog_sync.dart';

class _Request {
  _Request(this.text, Future<void> cancelled) {
    unawaited(cancelled.then((_) => wasCancelled = true));
  }

  final String text;
  final reply = Completer<List<String>>();
  bool wasCancelled = false;
}

class _Catalog implements CatalogRepository {
  final requests = <_Request>[];
  final events =
      StreamController<({String label, bool hasUpdates})>.broadcast();
  final lifecycle = LevitScopeLifecycleController();
  late CatalogSyncController controller;

  @override
  Stream<({String label, bool hasUpdates})> get syncEvents => events.stream;

  @override
  Future<List<String>> search(String text, {required Future<void> cancelled}) {
    final request = _Request(text, cancelled);
    requests.add(request);
    return request.reply.future;
  }

  Future<void> mount(WidgetTester tester) async {
    addTearDown(() => events.close());
    await tester.pumpWidget(LScope(
      lifecycle: lifecycle,
      configure: (scope) {
        controller = scope.put(() => CatalogSyncController(this));
      },
      child: const SizedBox.shrink(),
    ));
    await tester.pump();
    expect(requests.single.text, isEmpty);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await closeScopeLifecycleInTest(lifecycle,
        pump: tester.pump, runAsync: tester.runAsync);
    expect(controller.isDisposed, isTrue);
    expect(events.hasListener, isFalse);
  }
}

void main() {
  testWidgets('a slow initial refresh cannot replace newer search results',
      (tester) async {
    final repo = _Catalog();
    await repo.mount(tester);
    final initial = repo.requests.single;
    repo.controller.query.value = 'new';
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(repo.requests.last.text, 'new');
    repo.requests.last.reply.complete(['new']);
    await tester.pump();
    initial.reply.complete(['obsolete']);
    await tester.pump();
    expect(repo.controller.items.value, ['new']);
    await repo.close(tester);
  });

  for (final fails in [false, true]) {
    testWidgets(
        'a stale ${fails ? "failure" : "success"} leaves the next A loading',
        (tester) async {
      final repo = _Catalog();
      await repo.mount(tester);
      final c = repo.controller;
      repo.requests.single.reply.complete(['initial']);
      await tester.pump();
      c.query.value = 'A';
      await tester.pump(const Duration(milliseconds: 300));
      final first = repo.requests.last;
      expect(first.text, 'A');
      c.query.value = 'B';
      await tester.pump();
      expect(first.wasCancelled, isTrue);
      await tester.pump(const Duration(milliseconds: 150));
      c.query.value = 'A';
      await tester.pump(const Duration(milliseconds: 299));
      expect(repo.requests.length, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(repo.requests.map((r) => r.text), ['', 'A', 'A']);
      if (fails) {
        first.reply.completeError(TimeoutException('old A'));
      } else {
        first.reply.complete(['old A']);
      }
      await tester.pump();
      expect(c.items.value, ['initial']);
      expect(c.loading(), isTrue);
      expect(c.error(), isNull);
      repo.requests.last.reply.complete(['new A']);
      await tester.pump();
      expect(c.items.value, ['new A']);
      expect(c.loading(), isFalse);
      await repo.close(tester);
    });
  }

  testWidgets('sync refresh cancels debounce and current errors clear on retry',
      (tester) async {
    final repo = _Catalog();
    await repo.mount(tester);
    final c = repo.controller;
    c.query.value = 'filtered';
    repo.events.add((label: 'Updated', hasUpdates: true));
    await tester.pump();
    expect(c.syncStatus(), 'Updated');
    expect(repo.requests.last.text, 'filtered');
    repo.requests.first.reply.complete(['stale']);
    repo.requests.last.reply.completeError(TimeoutException('offline'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(repo.requests.length, 2);
    expect(c.items, isEmpty);
    expect(c.error(), contains('offline'));
    expect(c.loading(), isFalse);
    final retry = c.refresh();
    await tester.pump();
    expect(c.error(), isNull);
    expect(c.loading(), isTrue);
    repo.requests.last.reply.complete(['fresh']);
    await retry;
    expect(c.items.value, ['fresh']);
    expect(c.loading(), isFalse);
    await repo.close(tester);
  });

  testWidgets('closing during debounce prevents another request',
      (tester) async {
    final repo = _Catalog();
    await repo.mount(tester);
    repo.requests.single.reply.complete([]);
    await tester.pump();
    repo.controller.query.value = 'pending';
    await repo.close(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(repo.requests.length, 1);
  });

  testWidgets(
      'an initial repository error is visible without an awaiting caller',
      (tester) async {
    final repo = _Catalog();
    await repo.mount(tester);
    repo.requests.single.reply.completeError(StateError('catalog unavailable'));
    await tester.pump();
    expect(repo.controller.error(), contains('catalog unavailable'));
    expect(repo.controller.loading(), isFalse);
    await repo.close(tester);
  });

  testWidgets(
      'unmount waits for a cancelled read without publishing its result',
      (tester) async {
    final repo = _Catalog();
    await repo.mount(tester);
    final request = repo.requests.single;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(request.wasCancelled, isTrue);
    expect(repo.controller.isDisposed, isFalse);
    repo.events.add((label: 'Closing', hasUpdates: true));
    request.reply.complete(['too late']);
    await repo.close(tester);
    expect(repo.controller.items, isEmpty);
    expect(repo.controller.syncStatus(), 'Synced');
    expect(repo.requests.length, 1);
  });
}
