import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import 'inspector_navigation_controller.dart';
import 'inspector_session_controller.dart';

/// Owns the Timeline tab's search input, category filter, and memoized event list.
class TimelineController extends LevitController {
  TimelineController(this.session, this._navigation);

  final InspectorSessionController session;
  final InspectorNavigationController _navigation;

  /// Search query for the Timeline tab.
  final search = ''.lx.named('timelineSearch');

  /// Optional category filter (`state`, `di`, `log`, `custom`, `error`, etc.).
  final category = LxVar<String?>(null).named('timelineCategory');

  /// Owned text controller and focus node for the Timeline search input.
  late final TextEditingController searchInput = own(TextEditingController());
  late final FocusNode searchFocus = own(FocusNode());

  late final _filteredTimeline = lxComputed(() {
    session.timelineRevision();
    final query = search().trim().toLowerCase();
    final activeCategory = category();
    final matched = <LevitEventEnvelope>[];
    for (final envelope in session.snapshot.events.reversed) {
      if (!session.matchesEvent(envelope, activeCategory, query)) continue;
      matched.add(envelope);
    }
    return matched;
  }, name: 'filteredTimeline');

  late final _retainedCount = lxComputed(() {
    session.timelineRevision();
    return session.snapshot.events.length;
  }, name: 'retainedTimelineCount');

  /// Filtered timeline events in reverse-chronological order (newest first).
  List<LevitEventEnvelope> get filteredTimeline => _filteredTimeline();

  /// Total number of retained events in the current session timeline.
  int get retainedCount => _retainedCount();

  /// Clears the Timeline search query and text field.
  void clearSearch() {
    searchInput.clear();
    search.value = '';
  }

  /// Clears search text, sets [nextCategory], and switches to the Timeline tab.
  void openForCategory(String? nextCategory) {
    Levit.batch(() {
      searchInput.clear();
      search.value = '';
      category.value = nextCategory;
      _navigation.activeTabIndex.value = 3;
    });
  }

  /// Clears locally retained timeline history without modifying the target app.
  void clearLocalHistory() => session.clearLocalTimeline();

  /// Focuses the Timeline search input.
  void focusSearch() => searchFocus.requestFocus();
}
