# Searchable async catalog

Run `flutter run -d chrome` from this package.
Run `flutter test` for deterministic controller and lifetime regressions.

The route owns `CatalogController`, which owns its repository, task engine and
`LevitAsyncMap` from `package:levit_flutter/utilities.dart`. Query keys contain search text and page number. Search resets to
page zero; previous/next navigation reuses retained pages. Refresh keeps the same
handle and shows retained rows while loading or reporting a failure.

Star a row to update an application-owned overlay immediately. Enable **Reject
next save** to see rollback; successful saves persist in the demo repository.
Concurrent saves for the same row are disabled. Mutation state belongs to the
controller, not the query framework. No network or credentials are required.

Repository delays support cancellation. Route cleanup waits for query/save task
finally blocks before closing the repository. Tests cover pagination, refresh
identity, immediate optimistic updates, rollback and cleanup ordering.

## Append feed

Run `flutter run -d chrome -t lib/feed_main.dart` for load-more pagination over
a cursor API. `FeedController` in [`lib/feed.dart`](lib/feed.dart) keeps every
policy explicit, because they differ between applications:

- **Duplicates:** server pages overlap, so rows are keyed (`keyOf`) and a row
  already shown is skipped. The server offset and the displayed row count
  drift apart.
- **Query change:** a new search starts a new revision and restarts the
  `'feed'` task, so a pending continuation is cancelled and any reply from an
  older revision is ignored.
- **Failure:** a failed page keeps the rows already shown and its cursor.
  **Retry** asks for the same page again. Turn on **Fail next page** to try it.
- **End of list:** no cursor, or a cursor that does not advance, ends the list.

Tests cover duplicate removal, a stale continuation after a query change, retry
at the same cursor, both end-of-list rules and cancellation when the route
closes.

