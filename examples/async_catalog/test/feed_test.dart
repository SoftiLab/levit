import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:levit_example_async_catalog/feed.dart';
import 'package:levit_example_async_catalog/feed_main.dart';

/// Holds requests for chosen cursors until the test releases them.
class _Gate {
  final _held = <int, Completer<void>>{};
  final requested = <(String, int)>[];

  void hold(int cursor) => _held[cursor] = Completer<void>();
  void release(int cursor) => _held.remove(cursor)?.complete();

  Future<void> call(String query, int cursor) async {
    requested.add((query, cursor));
    await _held[cursor]?.future;
  }
}

FeedController _controller(_Gate gate, {int pageSize = 6, int overlap = 1}) =>
    FeedController(
      repository: FeedRepository(
        latency: Duration.zero,
        pageSize: pageSize,
        overlap: overlap,
        onRequest: gate.call,
      ),
    );

List<int> _ids(FeedController feed) => [for (final r in feed.rows) r.id];

void main() {
  group('Append feed', () {
    test('appends pages and removes rows repeated by overlapping pages',
        () async {
      final gate = _Gate();
      final feed = _controller(gate);
      await feed.search('');
      expect(_ids(feed), [0, 1, 2, 3, 4, 5]);
      // The next page starts at server offset 5 and repeats row 5.
      expect(feed.nextCursor.value, 5);

      await feed.loadMore();
      expect(_ids(feed), [for (var i = 0; i <= 10; i++) i]);
      expect(gate.requested.last, ('', 5));
      await feed.onClose();
    });

    test('ignores a continuation that was pending when the query changed',
        () async {
      final gate = _Gate();
      final feed = _controller(gate);
      await feed.search('');
      gate.hold(5);
      final stale = feed.loadMore();
      await pumpEventQueue();
      expect(gate.requested.last, ('', 5));

      await feed.search('Story 3');
      gate.release(5);
      await stale;
      // Story 3 and Story 30–39 match; nothing from the old query leaked in.
      expect(feed.rows.every((r) => r.title.contains('Story 3')), isTrue);
      expect(feed.query.value, 'Story 3');
      expect(feed.loading.value, isFalse);
      await feed.onClose();
    });

    test('a failed continuation keeps rows and retries at the same cursor',
        () async {
      final gate = _Gate();
      final feed = _controller(gate);
      await feed.search('');
      final shown = _ids(feed);

      feed.failNext.value = true;
      await feed.loadMore();
      expect(feed.error.value, isA<StateError>());
      expect(_ids(feed), shown);
      expect(feed.nextCursor.value, 5);

      // loadMore waits for an explicit retry after a failure.
      await feed.loadMore();
      expect(gate.requested.where((r) => r.$2 == 5), hasLength(1));

      await feed.retry();
      expect(feed.error.value, isNull);
      expect(gate.requested.where((r) => r.$2 == 5), hasLength(2));
      expect(_ids(feed).length, greaterThan(shown.length));
      await feed.onClose();
    });

    test('a cursor that does not advance ends the list', () async {
      final gate = _Gate();
      // With overlap equal to the page size, the next cursor equals the
      // current one.
      final feed = _controller(gate, pageSize: 3, overlap: 3);
      await feed.search('');
      expect(_ids(feed), [0, 1, 2]);
      expect(feed.nextCursor.value, isNull);
      expect(feed.hasMore, isFalse);

      await feed.loadMore();
      expect(gate.requested, hasLength(1));
      await feed.onClose();
    });

    test('the end of the data ends the list', () async {
      final gate = _Gate();
      final feed = _controller(gate, pageSize: 50, overlap: 0);
      await feed.search('');
      expect(feed.rows.length, 40);
      expect(feed.hasMore, isFalse);
      await feed.onClose();
    });

    testWidgets('closing the route cancels the pending load', (tester) async {
      final gate = _Gate()..hold(0);
      late FeedController feed;
      await tester.pumpWidget(
        FeedApp(
          createController: () => feed = _controller(gate),
        ),
      );
      // The first page is requested once the controller's onInit has run.
      for (var i = 0; i < 5 && gate.requested.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(gate.requested, [('', 0)]);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      gate.release(0);
      await tester.pumpAndSettle();
      expect(feed.isClosed, isTrue);
      expect(feed.rows, isEmpty);
    });

    testWidgets('load more appends rows in the list', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gate = _Gate();
      await tester.pumpWidget(
        FeedApp(createController: () => _controller(gate)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Story 6'), findsOneWidget);
      expect(find.text('Story 7'), findsNothing);

      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Story 7'), findsOneWidget);
      expect(find.text('Story 6'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
