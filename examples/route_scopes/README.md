# Route Scopes Example

## Purpose & Scope

`route_scopes` demonstrates when route lifetime is the meaningful ownership boundary in Flutter.

## Conceptual Overview

The example focuses on:

- `LRouteScope` for route-owned synchronous controller setup.
- `LRouteScope.async` for route-owned async initialization with loading UI.
- Reactive `current` / `covered` visibility updates through `LRouteVisibility`.
- Deterministic disposal when a route is popped or replaced.

## Getting Started

```bash
flutter pub get
flutter run
```

## Design Principles

- Keep route-local controllers tied to route lifetime, not arbitrary widget rebuilds.
- Make route coverage visible through a shared journal instead of implicit behavior.
- Use async route scopes only when the route itself owns the initialization step.

## Cold GoRouter deep link

Run `flutter run -d chrome -t lib/academic_deep_link.dart`. The default
location requests the fall period. To try a different cold link, open
`/#/workspace?period=spring` on the same host and port in a new tab.
Sign in to mount the workspace and apply the
period. Sign out to dispose the workspace while keeping the router alive.
Authentication is simulated. Run `flutter test test/academic_deep_link_test.dart`
to check URI encoding, refresh, period changes, and scope replacement.
