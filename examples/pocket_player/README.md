# Pocket Player Example

## Purpose & Scope

`pocket_player` shows Levit working **alongside** Flutter's `StatefulWidget`
rather than replacing it. A small music player (simulated playback, no audio)
puts each kind of state where it belongs.

## Where state lives

| State | Tool | Widget |
| :-- | :-- | :-- |
| Queue, current track, playback position, play/skip/seek logic | `PlayerController` in an `LScope` | shared by every widget |
| `TabController` (needs vsync) | `State` + `SingleTickerProviderStateMixin` + `LevitStateMixin` | `PlayerShell` |
| Spinning record `AnimationController`, driven by `isPlaying` through an owned `LxWorker`; `didUpdateWidget` restarts the turn on a new track | `State` + `SingleTickerProviderStateMixin` + `LevitStateMixin` | `Artwork` |
| Filter text, scroll position and a `lxComputed` filtered list that survive tab switches | `State` + `AutomaticKeepAliveClientMixin` + `LevitStateMixin` | `QueueView` |
| Drag preview while scrubbing (the controller gets one `seek` on release) | `LStateBuilder` | `SeekBar` |
| Expanded details row per track, following its track through reorders by `Key` | `LStateBuilder` | `TrackTile` |

The rule of thumb:

- **Shared or business state** → a controller in a scope.
- **Widget-lifetime state that needs Flutter's `State` features** (vsync,
  keep-alive, restoration, lifecycle hooks, Flutter controllers) → an ordinary
  `State` with `LevitStateMixin` for `own(...)` and `lx*` ownership.
- **Tiny UI state used in one place** → `LStateBuilder`.

## Getting Started

```bash
flutter pub get
flutter run
flutter test
```

The tests check that a seek drag stays local until release, that both players
ignore a drag when playback advances to another track, that the artwork
spins only while playing and restarts on a new track, that the queue tab keeps
its filter across tab switches, that an expanded tile keeps its state through
filtering, and that closing the player releases the controller and its clock.
