import 'dart:async';
import 'package:levit_flutter/levit_flutter.dart';

/// One row of the feed.
class FeedItem {
  const FeedItem(this.id, this.title);
  final int id;
  final String title;
}

/// A page of rows and the server cursor for the next one (`null` at the end).
typedef FeedPage = ({List<FeedItem> items, int? nextCursor});

/// Demo server with offset cursors.
///
/// Pages overlap by [overlap] rows, as happens when rows are inserted on the
/// server between requests, so the client must remove duplicates. The server
/// offset and the number of displayed rows therefore drift apart.
class FeedRepository implements LevitDisposable {
  FeedRepository({
    this.latency = const Duration(milliseconds: 300),
    this.pageSize = 6,
    this.overlap = 1,
    this.onRequest,
  });

  final Duration latency;
  final int pageSize;
  final int overlap;

  /// Test hook that runs before each reply, for example to hold a request.
  final FutureOr<void> Function(String query, int cursor)? onRequest;

  /// Makes the next request fail once, for the retry demo.
  bool failNext = false;
  bool closed = false;

  final _items = [
    for (var i = 0; i < 40; i++) FeedItem(i, 'Story ${i + 1}'),
  ];

  Future<FeedPage> page(
    String query,
    int cursor,
    LevitTaskContext context,
  ) async {
    if (closed) throw StateError('Repository closed');
    final elapsed = Completer<void>();
    final timer = Timer(latency, elapsed.complete);
    try {
      await Future.any([elapsed.future, context.cancelled]);
    } finally {
      timer.cancel();
    }
    await onRequest?.call(query, cursor);
    context.throwIfCancelled();
    if (failNext) {
      failNext = false;
      throw StateError('The next page could not be loaded.');
    }
    final matches = [
      for (final item in _items)
        if (item.title.toLowerCase().contains(query.toLowerCase())) item,
    ];
    final end = cursor + pageSize;
    return (
      items: matches.skip(cursor).take(pageSize).toList(),
      nextCursor: end < matches.length ? end - overlap : null,
    );
  }

  @override
  Future<void> dispose() async {
    closed = true;
  }
}

/// Load-more pagination over a cursor API, with every policy explicit.
///
/// - **Key extraction:** [keyOf] identifies a row; a row whose key was already
///   shown is skipped.
/// - **Merge:** unseen rows are appended in server order.
/// - **End of list:** the list ends when the server returns no cursor, or a
///   cursor that does not advance (which would otherwise loop forever).
/// - **Query change:** [search] starts a new revision. The first page runs
///   under the `'feed'` task ID with restart, so a pending continuation is
///   cancelled, and any reply from an older revision is ignored.
/// - **Failure:** a failed continuation keeps the rows already shown and the
///   cursor it failed at, so [retry] asks for the same page again.
///
/// These choices are application policy, so they stay in this controller
/// rather than in a generic pagination type.
class FeedController extends LevitController with LevitTasksMixin {
  FeedController({
    FeedRepository? repository,
    Object Function(FeedItem item)? keyOf,
  }) : keyOf = keyOf ?? ((item) => item.id) {
    _repository = own(repository ?? FeedRepository());
  }

  late final FeedRepository _repository;

  /// Identifies rows for duplicate removal.
  final Object Function(FeedItem item) keyOf;

  final query = ''.lx;
  final rows = <FeedItem>[].lx;

  /// Server cursor of the next page; `null` when the list has ended.
  final nextCursor = LxVar<int?>(0);
  final loading = false.lx;
  final error = LxVar<Object?>(null);

  /// Makes the repository fail its next request (demo switch).
  final failNext = false.lx;

  final _seen = <Object>{};
  int _revision = 0;

  bool get hasMore => nextCursor.value != null;

  @override
  void onInit() {
    super.onInit();
    unawaited(search(''));
  }

  /// Starts over for [text]: clears the rows and loads the first page.
  Future<void> search(String text) {
    final revision = ++_revision;
    _seen.clear();
    Levit.batch(() {
      query.value = text.trim();
      rows.clear();
      nextCursor.value = 0;
      error.value = null;
    });
    return _load(revision, 0, restart: true);
  }

  /// Loads the page at the current cursor, unless the list has ended, a load
  /// is running, or the last continuation failed (use [retry]).
  Future<void> loadMore() async {
    final cursor = nextCursor.value;
    if (cursor == null || loading.value || error.value != null) return;
    await _load(_revision, cursor, restart: false);
  }

  /// Asks again for the page that failed, at the same cursor.
  Future<void> retry() {
    error.value = null;
    return loadMore();
  }

  bool _current(int revision) => revision == _revision && !isClosed;

  Future<void> _load(int revision, int cursor, {required bool restart}) async {
    final text = query.value;
    _repository.failNext = failNext.value;
    failNext.value = false;
    loading.value = true;
    error.value = null;
    Future<FeedPage> work(LevitTaskContext context) async {
      final page = await _repository.page(text, cursor, context);
      context.throwIfCancelled();
      return page;
    }

    try {
      final page = restart
          ? await runLatest<FeedPage>('feed', work)
          : await runDrop<FeedPage>('feed', work);
      if (!_current(revision)) return; // A newer search owns the list now.
      _apply(cursor, page);
      loading.value = false;
    } on LevitTaskDroppedException {
      // Another load for this feed is already running and owns `loading`.
    } on LevitTaskCancelledException {
      // Superseded by a newer search, or the route is closing.
    } catch (e) {
      if (_current(revision)) {
        Levit.batch(() {
          error.value = e;
          loading.value = false;
        });
      }
    }
  }

  void _apply(int cursor, FeedPage page) {
    final fresh = [
      for (final item in page.items)
        if (_seen.add(keyOf(item))) item,
    ];
    final next = page.nextCursor;
    Levit.batch(() {
      rows.addAll(fresh);
      nextCursor.value = next == null || next <= cursor ? null : next;
    });
  }
}
