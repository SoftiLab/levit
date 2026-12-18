import 'dart:async';
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';

/// One playable track. Plain immutable data: reactivity lives in the
/// controller, not in the model.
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
/// Everything here is either shared by several widgets (the queue, the
/// current track, the playback position) or is business logic (advancing,
/// skipping, seeking), so it belongs in a controller owned by an `LScope`.
/// Widget-local concerns (a drag preview, an expanded tile, an animation)
/// stay in the widgets: see `pocket_player.dart`.
class PlayerController extends LevitController {
  PlayerController({
    this.tracks = demoTracks,
    this.tick = const Duration(milliseconds: 250),
  });

  /// The initial play order.
  final List<Track> tracks;

  /// How often the simulated playback clock advances [position].
  final Duration tick;

  late final queue = own(tracks.lx);
  late final currentIndex = own(0.lx);
  late final isPlaying = own(false.lx);
  late final position = own(Duration.zero.lx);

  /// The track at [currentIndex]; recomputed when the queue or index changes.
  late final current = lxComputed(() => queue[currentIndex()]);

  @override
  void onInit() {
    super.onInit();
    // Owned: cancelled when the scope that owns this controller closes.
    own(Timer.periodic(tick, (_) => _advance()));
  }

  void _advance() {
    if (!isPlaying.value) return;
    final next = position.value + tick;
    if (next >= current.value.length) {
      skipNext();
    } else {
      position.value = next;
    }
  }

  void togglePlay() => isPlaying.value = !isPlaying.value;

  void skipNext() => _select((currentIndex.value + 1) % queue.length);

  void skipPrevious() {
    // Like most players: restart the track unless it has barely started.
    if (position.value > const Duration(seconds: 3)) {
      position.value = Duration.zero;
      return;
    }
    _select((currentIndex.value - 1 + queue.length) % queue.length);
  }

  void seek(Duration to) {
    final length = current.value.length;
    position.value =
        to < Duration.zero ? Duration.zero : (to > length ? length : to);
  }

  /// Starts [track] from the beginning.
  void playTrack(Track track) {
    _select(queue.indexOf(track));
    isPlaying.value = true;
  }

  /// Moves [track] right after the current track.
  void playNext(Track track) {
    final playing = current.value;
    if (identical(track, playing)) return;
    Levit.batch(() {
      queue.remove(track);
      final at = queue.indexOf(playing);
      queue.insert(at + 1, track);
      currentIndex.value = at;
    });
  }

  void _select(int index) {
    Levit.batch(() {
      currentIndex.value = index;
      position.value = Duration.zero;
    });
  }
}

/// Formats a duration as `m:ss`.
String formatClock(Duration value) {
  final seconds = value.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Pocket Player: Levit working alongside Flutter's `StatefulWidget`.
///
/// Each kind of state lives where it belongs:
/// - **Shared or business state** → [PlayerController], owned by an `LScope`.
/// - **Widget-lifetime state that needs Flutter's `State` features** (vsync,
///   keep-alive, `didUpdateWidget`, Flutter controllers) → an ordinary `State`
///   with `LevitStateMixin`: [PlayerShell], [Artwork], [QueueView].
/// - **Tiny UI state used in one place** → `LStateBuilder`: [SeekBar],
///   [TrackTile].
class PocketPlayerApp extends StatelessWidget {
  const PocketPlayerApp({super.key, this.createPlayer = PlayerController.new});

  /// Builds the screen's controller. Tests pass a faster clock.
  final PlayerController Function() createPlayer;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Pocket Player',
        theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
        home: LScope.put<PlayerController>(createPlayer,
            child: const PlayerShell()),
      );
}

/// App shell with two tabs.
///
/// `TabController` needs a `TickerProvider`, which only a `State` can give.
/// Flutter supplies the ticker; `LevitStateMixin` disposes the controller.
class PlayerShell extends StatefulWidget {
  const PlayerShell({super.key});

  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  late final tabs = own(TabController(length: 2, vsync: this));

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
    final player = context.levit.find<PlayerController>();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          LWatch(() => Artwork(trackId: player.current().id)),
          const SizedBox(height: 24),
          LWatch(() {
            final track = player.current();
            return Column(
              children: [
                Text(track.title,
                    style: Theme.of(context).textTheme.titleLarge),
                Text(track.artist),
              ],
            );
          }),
          const SizedBox(height: 16),
          const SeekBar(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                  tooltip: 'Previous',
                  icon: const Icon(Icons.skip_previous),
                  onPressed: player.skipPrevious),
              LWatch(
                () => IconButton.filled(
                  key: const Key('play'),
                  tooltip: player.isPlaying() ? 'Pause' : 'Play',
                  iconSize: 40,
                  icon:
                      Icon(player.isPlaying() ? Icons.pause : Icons.play_arrow),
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
/// The showcase widget for Levit inside a `StatefulWidget`:
/// - **Levit → Flutter:** an owned `LxWorker` turns the reactive
///   `isPlaying` into imperative `repeat()` / `stop()` calls on an
///   `AnimationController`.
/// - **Flutter's own lifecycle:** `didUpdateWidget` restarts the turn when the
///   track changes. Levit does not wrap or replace it.
/// - **Ownership:** the controller and the worker are released in `dispose`.
class Artwork extends StatefulWidget {
  const Artwork({super.key, required this.trackId});

  final String trackId;

  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork>
    with SingleTickerProviderStateMixin, LevitStateMixin {
  // `context.levit.find` does not subscribe, so it is safe in `initState`.
  late final player = context.levit.find<PlayerController>();
  late final spin = own(
      AnimationController(vsync: this, duration: const Duration(seconds: 4)));

  @override
  void initState() {
    super.initState();
    _follow(player.isPlaying.value);
    own(LxWorker(player.isPlaying, _follow));
  }

  @override
  void didUpdateWidget(Artwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackId != widget.trackId) {
      spin.value = 0; // Setting the value stops the animation.
      _follow(player.isPlaying.value);
    }
  }

  void _follow(bool playing) => playing ? spin.repeat() : spin.stop();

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
/// receives a single `seek` on release. That preview is state of this widget
/// alone, so it lives in `LStateBuilder` rather than in the controller.
class SeekBar extends StatelessWidget {
  const SeekBar({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.levit.find<PlayerController>();
    return LStateBuilder(
      create: () => (track: LxVar<Track?>(null), preview: 0.0.lx),
      builder: (context, drag) {
        final track = player.current();
        final length = track.length.inMilliseconds.toDouble();
        // While dragging, the live position is not read, so playback ticks do
        // not rebuild the bar under the user's finger.
        // An automatic track change invalidates the old gesture.
        final value = identical(drag.track(), track)
            ? drag.preview()
            : player.position().inMilliseconds.toDouble().clamp(0.0, length);
        return Column(
          children: [
            Slider(
              key: const Key('seek'),
              value: value,
              max: length,
              onChangeStart: (v) {
                drag.preview.value = v;
                drag.track.value ??= track;
              },
              onChanged: (v) => drag.preview.value = v,
              onChangeEnd: (v) {
                final target = drag.track.value;
                drag.track.value = null;
                if (identical(target, player.current.value)) {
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
/// to Now Playing, so the filter text and scroll position survive. The
/// `TextEditingController`, `ScrollController` and the local `query` are owned
/// by `LevitStateMixin`; `visible` combines the controller's queue with the
/// widget's own query.
class QueueView extends StatefulWidget {
  const QueueView({super.key});

  @override
  State<QueueView> createState() => _QueueViewState();
}

class _QueueViewState extends State<QueueView>
    with AutomaticKeepAliveClientMixin, LevitStateMixin {
  late final player = context.levit.find<PlayerController>();
  late final scroll = own(ScrollController());
  late final search = own(TextEditingController());
  late final query = own(''.lx);
  late final visible = lxComputed(() {
    final q = query().trim().toLowerCase();
    return [
      for (final track in player.queue)
        if (q.isEmpty ||
            track.title.toLowerCase().contains(q) ||
            track.artist.toLowerCase().contains(q))
          track,
    ];
  });

  @override
  bool get wantKeepAlive => true;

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
          child: LWatch(() {
            final currentId = player.current().id;
            return ListView(
              controller: scroll,
              children: [
                // Keys let each tile's local state follow its track when the
                // filter or "Play next" reorders the list.
                for (final track in visible())
                  TrackTile(
                      key: ValueKey(track.id),
                      track: track,
                      isCurrent: track.id == currentId),
              ],
            );
          }),
        ),
      ],
    );
  }
}

/// One queue entry with an expandable details row.
///
/// Whether a tile is expanded matters to nobody else, so it is local
/// `LStateBuilder` state. Tiles come and go as the list changes; each one
/// closes its own state when it unmounts.
class TrackTile extends StatelessWidget {
  const TrackTile({super.key, required this.track, required this.isCurrent});

  final Track track;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final player = context.levit.find<PlayerController>();
    return LStateBuilder(
      create: () => (expanded: false.lx),
      builder: (context, tile) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            selected: isCurrent,
            leading: Icon(isCurrent ? Icons.equalizer : Icons.music_note),
            title: Text(track.title),
            subtitle: Text(track.artist),
            onTap: () => player.playTrack(track),
            trailing: IconButton(
              key: ValueKey('more-${track.id}'),
              tooltip: tile.expanded() ? 'Less' : 'More',
              icon:
                  Icon(tile.expanded() ? Icons.expand_less : Icons.expand_more),
              onPressed: () => tile.expanded.value = !tile.expanded.value,
            ),
          ),
          if (tile.expanded())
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
      ),
    );
  }
}
