// Pocket Player without Levit: plain Flutter only.
//
// The same app as `pocket_player.dart`, written with what the Flutter SDK
// ships: `ValueNotifier`, `InheritedWidget`, `ListenableBuilder` and
// `setState`. Widget names, keys and behavior match (only the app widget is
// renamed, to `PocketPlayerAppVanilla`), so the two files compare line by
// line. Run it with `flutter run -t lib/pocket_player_vanilla.dart`.
import 'dart:async';

import 'package:flutter/material.dart';

void main() {
  runApp(const PocketPlayerAppVanilla());
}

/// One playable track. Plain immutable data.
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.length,
  });

  final String id;
  final String title;
  final String artist;
  final Duration length;
}

/// Made-up demo catalog.
const demoTracks = [
  Track(
    id: 'static',
    title: 'Morning Static',
    artist: 'The Long Afternoons',
    length: Duration(minutes: 3, seconds: 12),
  ),
  Track(
    id: 'paper',
    title: 'Paper Lanterns',
    artist: 'Quiet Harbor',
    length: Duration(minutes: 2, seconds: 48),
  ),
  Track(
    id: 'orbit',
    title: 'Slow Orbit',
    artist: 'Night Shift Radio',
    length: Duration(minutes: 4, seconds: 5),
  ),
  Track(
    id: 'tides',
    title: 'Low Tides',
    artist: 'Quiet Harbor',
    length: Duration(minutes: 3, seconds: 31),
  ),
  Track(
    id: 'neon',
    title: 'Neon Gardens',
    artist: 'The Long Afternoons',
    length: Duration(minutes: 2, seconds: 57),
  ),
  Track(
    id: 'compass',
    title: 'Broken Compass',
    artist: 'Night Shift Radio',
    length: Duration(minutes: 3, seconds: 44),
  ),
];

/// Shared playback state and business logic for the whole player screen.
///
/// One `ValueNotifier` per field keeps rebuilds focused: a playback tick
/// notifies [position] only, so the title or the queue do not rebuild.
/// There is no computed value, so [current] is a plain getter and widgets
/// that show it listen to [currentListenable]. Everything created here is
/// released by hand in [dispose], which [PlayerScope] calls.
class PlayerController {
  PlayerController({
    this.tracks = demoTracks,
    this.tick = const Duration(milliseconds: 250),
  }) : queue = ValueNotifier(List.unmodifiable(tracks)) {
    _clock = Timer.periodic(tick, (_) => _advance());
  }

  /// The initial play order.
  final List<Track> tracks;

  /// How often the simulated playback clock advances [position].
  final Duration tick;

  /// The play order. Replaced as a whole on change: `ValueNotifier` only
  /// notifies when the value is a new object.
  final ValueNotifier<List<Track>> queue;
  final currentIndex = ValueNotifier(0);
  final isPlaying = ValueNotifier(false);
  final position = ValueNotifier(Duration.zero);

  /// Notifies when [current] may have changed.
  late final Listenable currentListenable =
      Listenable.merge([queue, currentIndex]);

  late final Timer _clock;

  /// Whether [dispose] has run.
  bool get isClosed => _closed;
  bool _closed = false;

  /// The track at [currentIndex].
  Track get current => queue.value[currentIndex.value];

  void _advance() {
    if (!isPlaying.value) return;
    final next = position.value + tick;
    if (next >= current.length) {
      skipNext();
    } else {
      position.value = next;
    }
  }

  void togglePlay() => isPlaying.value = !isPlaying.value;

  void skipNext() => _select((currentIndex.value + 1) % queue.value.length);

  void skipPrevious() {
    // Like most players: restart the track unless it has barely started.
    if (position.value > const Duration(seconds: 3)) {
      position.value = Duration.zero;
      return;
    }
    _select((currentIndex.value - 1 + queue.value.length) % queue.value.length);
  }

  void seek(Duration to) {
    final length = current.length;
    position.value =
        to < Duration.zero ? Duration.zero : (to > length ? length : to);
  }

  /// Starts [track] from the beginning.
  void playTrack(Track track) {
    _select(queue.value.indexOf(track));
    isPlaying.value = true;
  }

  /// Moves [track] right after the current track.
  void playNext(Track track) {
    final playing = current;
    if (identical(track, playing)) return;
    final reordered = [...queue.value]..remove(track);
    final at = reordered.indexOf(playing);
    reordered.insert(at + 1, track);
    // Two notifiers change; listeners run twice, but Flutter rebuilds once
    // per frame, so the screen never shows the in-between state.
    queue.value = List.unmodifiable(reordered);
    currentIndex.value = at;
  }

  void _select(int index) {
    currentIndex.value = index;
    position.value = Duration.zero;
  }

  /// Stops the clock and disposes every notifier.
  void dispose() {
    if (_closed) return;
    _closed = true;
    _clock.cancel();
    queue.dispose();
    currentIndex.dispose();
    isPlaying.dispose();
    position.dispose();
  }
}

/// Formats a duration as `m:ss`.
String formatClock(Duration value) {
  final seconds = value.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Creates a [PlayerController] for its subtree and disposes it on unmount.
///
/// This is the plain-Flutter stand-in for `LScope.put`: a `State` owns the
/// lifetime, an `InheritedWidget` makes it findable.
class PlayerScope extends StatefulWidget {
  const PlayerScope({super.key, required this.create, required this.child});

  final PlayerController Function() create;
  final Widget child;

  /// The nearest player. Does not subscribe, so it is safe in `initState`;
  /// the controller never changes for the life of the scope.
  static PlayerController of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_PlayerProvider>();
    assert(scope != null, 'No PlayerScope above this widget.');
    return scope!.player;
  }

  @override
  State<PlayerScope> createState() => _PlayerScopeState();
}

class _PlayerScopeState extends State<PlayerScope> {
  late final player = widget.create();

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _PlayerProvider(player: player, child: widget.child);
}

class _PlayerProvider extends InheritedWidget {
  const _PlayerProvider({required this.player, required super.child});

  final PlayerController player;

  @override
  bool updateShouldNotify(_PlayerProvider oldWidget) =>
      player != oldWidget.player;
}

/// Pocket Player, plain Flutter.
///
/// - **Shared or business state** → [PlayerController], owned by [PlayerScope].
/// - **Widget-lifetime state** → ordinary `State` classes that dispose what
///   they create: [PlayerShell], [Artwork], [QueueView].
/// - **Tiny UI state used in one place** → `StatefulWidget` + `setState`:
///   [SeekBar], [TrackTile].
class PocketPlayerAppVanilla extends StatelessWidget {
  const PocketPlayerAppVanilla(
      {super.key, this.createPlayer = PlayerController.new});

  /// Builds the screen's controller. Tests pass a faster clock.
  final PlayerController Function() createPlayer;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Pocket Player',
        theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
        home: PlayerScope(create: createPlayer, child: const PlayerShell()),
      );
}

/// App shell with two tabs.
class PlayerShell extends StatefulWidget {
  const PlayerShell({super.key});

  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Pocket Player'),
          bottom: TabBar(
            controller: tabs,
            tabs: const [
              Tab(text: 'Now Playing'),
              Tab(text: 'Queue'),
            ],
          ),
        ),
        body: TabBarView(
            controller: tabs, children: const [NowPlaying(), QueueView()]),
      );
}

/// The Now Playing tab. Stateless: it only arranges widgets that own their
/// own state.
class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key});

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ListenableBuilder(
            listenable: player.currentListenable,
            builder: (context, _) => Artwork(trackId: player.current.id),
          ),
          const SizedBox(height: 24),
          ListenableBuilder(
            listenable: player.currentListenable,
            builder: (context, _) {
              final track = player.current;
              return Column(
                children: [
                  Text(track.title,
                      style: Theme.of(context).textTheme.titleLarge),
                  Text(track.artist),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          const SeekBar(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  tooltip: 'Previous',
                  icon: const Icon(Icons.skip_previous),
                  onPressed: player.skipPrevious),
              ValueListenableBuilder(
                valueListenable: player.isPlaying,
                builder: (context, playing, _) => IconButton.filled(
                  key: const Key('play'),
                  tooltip: playing ? 'Pause' : 'Play',
                  iconSize: 40,
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  onPressed: player.togglePlay,
                ),
              ),
              IconButton(
                  tooltip: 'Next',
                  icon: const Icon(Icons.skip_next),
                  onPressed: player.skipNext),
            ],
          ),
        ],
      ),
    );
  }
}

/// A spinning record that follows the player.
///
/// A listener on `isPlaying` drives `repeat()` / `stop()`; it is added in
/// `initState` and must be removed in `dispose`, along with the controller.
class Artwork extends StatefulWidget {
  const Artwork({super.key, required this.trackId});

  final String trackId;

  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork> with SingleTickerProviderStateMixin {
  late final player = PlayerScope.of(context);
  late final spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void initState() {
    super.initState();
    _follow();
    player.isPlaying.addListener(_follow);
  }

  @override
  void didUpdateWidget(Artwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackId != widget.trackId) {
      spin.value = 0; // Setting the value stops the animation.
      _follow();
    }
  }

  @override
  void dispose() {
    player.isPlaying.removeListener(_follow);
    spin.dispose();
    super.dispose();
  }

  void _follow() => player.isPlaying.value ? spin.repeat() : spin.stop();

  @override
  Widget build(BuildContext context) {
    final swatch = Colors
        .primaries[widget.trackId.hashCode.abs() % Colors.primaries.length];
    return RotationTransition(
      turns: spin,
      child: Container(
        width: 200,
        height: 200,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
              colors: [swatch.shade800, swatch.shade300, swatch.shade800]),
        ),
        child: const Icon(Icons.music_note, size: 64, color: Colors.white),
      ),
    );
  }
}

/// Seek bar with a local drag preview.
///
/// While the user drags, only the widget's own preview moves: the controller
/// receives a single `seek` on release.
class SeekBar extends StatefulWidget {
  const SeekBar({super.key});

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  late final player = PlayerScope.of(context);
  // Merged once: a new `Listenable.merge` per build would resubscribe.
  late final _withPosition =
      Listenable.merge([player.currentListenable, player.position]);

  Track? _dragTrack;
  double _preview = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // While dragging, stop listening to the live position so playback ticks
      // do not rebuild the bar under the user's finger.
      listenable: _dragTrack == null ? _withPosition : player.currentListenable,
      builder: (context, _) {
        final track = player.current;
        final length = track.length.inMilliseconds.toDouble();
        final value = identical(_dragTrack, track)
            ? _preview
            : player.position.value.inMilliseconds
                .toDouble()
                .clamp(0.0, length);
        return Column(
          children: [
            Slider(
              key: const Key('seek'),
              value: value,
              max: length,
              onChangeStart: (v) => setState(() {
                _preview = v;
                _dragTrack ??= track;
              }),
              onChanged: (v) => setState(() => _preview = v),
              onChangeEnd: (v) {
                final target = _dragTrack;
                setState(() => _dragTrack = null);
                if (identical(target, player.current)) {
                  player.seek(Duration(milliseconds: v.round()));
                }
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(formatClock(Duration(milliseconds: value.round())),
                      key: const Key('elapsed')),
                  Text(formatClock(track.length)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The Queue tab.
///
/// `AutomaticKeepAliveClientMixin` keeps this tab alive when the user switches
/// to Now Playing, so the filter text and scroll position survive. The filter
/// is computed in the builder from the queue and the widget's own [query].
class QueueView extends StatefulWidget {
  const QueueView({super.key});

  @override
  State<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends State<QueueView>
    with AutomaticKeepAliveClientMixin {
  late final player = PlayerScope.of(context);
  final scroll = ScrollController();
  final search = TextEditingController();
  final query = ValueNotifier('');
  late final _listChanges = Listenable.merge([player.currentListenable, query]);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    scroll.dispose();
    search.dispose();
    query.dispose();
    super.dispose();
  }

  List<Track> _visible() {
    final q = query.value.trim().toLowerCase();
    return [
      for (final track in player.queue.value)
        if (q.isEmpty ||
            track.title.toLowerCase().contains(q) ||
            track.artist.toLowerCase().contains(q))
          track,
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required by AutomaticKeepAliveClientMixin.
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            key: const Key('filter'),
            controller: search,
            onChanged: (text) => query.value = text,
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Filter by title or artist'),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: _listChanges,
            builder: (context, _) {
              final currentId = player.current.id;
              return ListView(
                controller: scroll,
                children: [
                  // Keys let each tile's local state follow its track when the
                  // filter or "Play next" reorders the list.
                  for (final track in _visible())
                    TrackTile(
                        key: ValueKey(track.id),
                        track: track,
                        isCurrent: track.id == currentId),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One queue entry with an expandable details row.
///
/// Whether a tile is expanded matters to nobody else, so it is local
/// `setState` state.
class TrackTile extends StatefulWidget {
  const TrackTile({super.key, required this.track, required this.isCurrent});

  final Track track;
  final bool isCurrent;

  @override
  State<TrackTile> createState() => _TrackTileState();
}

class _TrackTileState extends State<TrackTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = widget.track;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          selected: widget.isCurrent,
          leading: Icon(widget.isCurrent ? Icons.equalizer : Icons.music_note),
          title: Text(track.title),
          subtitle: Text(track.artist),
          onTap: () => player.playTrack(track),
          trailing: IconButton(
            key: ValueKey('more-${track.id}'),
            tooltip: _expanded ? 'Less' : 'More',
            icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
        ),
        if (_expanded)
          Padding(
            key: ValueKey('details-${track.id}'),
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Row(
              children: [
                Text(formatClock(track.length)),
                const Spacer(),
                TextButton(
                    onPressed: () => player.playNext(track),
                    child: const Text('Play next')),
              ],
            ),
          ),
      ],
    );
  }
}
