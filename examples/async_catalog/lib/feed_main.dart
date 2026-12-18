// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'feed.dart';

/// Run with `flutter run -d chrome -t lib/feed_main.dart`.
void main() {
  runApp(const FeedApp());
}

class FeedApp extends StatelessWidget {
  const FeedApp({super.key, this.createController = FeedController.new});

  /// Builds the route's controller. Tests pass a faster repository.
  final FeedController Function() createController;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: FeedScreen(createController: createController),
      );
}

class FeedScreen extends StatelessWidget {
  const FeedScreen({super.key, required this.createController});

  final FeedController Function() createController;

  @override
  Widget build(BuildContext context) => LScopedView<FeedController>.put(
        createController,
        autoWatch: false,
        builder: (context, feed) => Scaffold(
          appBar: AppBar(title: const Text('Append feed')),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  key: const Key('feed-search'),
                  onChanged: feed.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search stories',
                  ),
                ),
              ),
              LWatch(
                () => SwitchListTile(
                  title: const Text('Fail next page'),
                  value: feed.failNext(),
                  onChanged: (value) => feed.failNext.value = value,
                ),
              ),
              Expanded(
                child: LWatch(() {
                  final rows = feed.rows.toList();
                  return ListView.builder(
                    itemCount: rows.length + 1,
                    itemBuilder: (context, index) => index < rows.length
                        ? ListTile(
                            key: ValueKey(rows[index].id),
                            title: Text(rows[index].title),
                          )
                        : const _FeedFooter(),
                  );
                }),
              ),
            ],
          ),
        ),
      );
}

/// Load more, progress, retry or end of list. Its own `LWatch` tracks the
/// reads here, because `ListView.builder` calls item builders later, outside
/// the list's watch.
class _FeedFooter extends StatelessWidget {
  const _FeedFooter();

  @override
  Widget build(BuildContext context) {
    final feed = context.levit.find<FeedController>();
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: LWatch(() {
          if (feed.loading()) return const CircularProgressIndicator();
          final error = feed.error();
          if (error != null) {
            return Column(
              children: [
                Text('$error'),
                TextButton(onPressed: feed.retry, child: const Text('Retry')),
              ],
            );
          }
          if (feed.nextCursor() == null) {
            return Text('${feed.rows.length} stories · end of list');
          }
          return OutlinedButton(
            onPressed: feed.loadMore,
            child: const Text('Load more'),
          );
        }),
      ),
    );
  }
}
