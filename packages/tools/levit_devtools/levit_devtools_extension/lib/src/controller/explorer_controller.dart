import 'package:flutter/widgets.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

import 'explorer_model.dart';
import 'inspector_navigation_controller.dart';
import 'inspector_preferences.dart';
import 'inspector_session_controller.dart';

/// Derived relationship links and search matches for the selected object.
typedef RelationshipViewData = ({
  Map<String, Set<String>> links,
  List<(String, ExplorerObject)> matches,
});

/// Owns State Explorer navigation, search/filtering, branch expansion, and
/// memoized projections over the live ownership graph.
class ExplorerController extends LevitController {
  ExplorerController(
    this.session,
    this._navigation,
    this._preferences,
  );

  final InspectorSessionController session;
  final InspectorNavigationController _navigation;
  final InspectorPreferences _preferences;

  final selection = LxVar<String?>(null).named('explorerSelection');
  final filter = ExplorerFilter.all.lxVar().named('explorerFilter');
  final search = ''.lx.named('explorerSearch');
  final _branchExpansion = <String, bool>{}.lx;
  final detailOnMobile = false.lx.named('detailOnMobile');
  final relationSearch = ''.lx.named('relationSearch');
  final relatedSearch = ''.lx.named('relatedSearch');
  final relatedFilter = LxVar<String?>(null).named('relatedFilter');

  // Owned Flutter ChangeNotifiers—disposed automatically via levit_flutter.
  late final TextEditingController searchInput = own(TextEditingController());
  late final FocusNode searchFocus = own(FocusNode());
  late final TextEditingController relationInput = own(TextEditingController());
  late final TextEditingController relatedInput = own(TextEditingController());

  late final _collapsedBranches = lxComputed(() {
    final model = session.explorer;
    final overrides = _branchExpansion.value;
    return {
      for (final id in model.children.keys.whereType<String>())
        if (!(overrides[id] ?? (model.objects[id]?.collectionKind == null))) id,
    };
  }, name: 'collapsedBranches');

  late final _selectedObject = lxComputed(() {
    final model = session.explorer;
    final id = selection();
    return id == null ? model.children[null]?.firstOrNull : model.objects[id];
  }, name: 'selectedObject');

  late final _visibleObjects = lxComputed(() {
    return session.explorer
        .rows(
          search(),
          filter(),
          _preferences.highListenerThreshold(),
          collapsedBranches,
        )
        .toList();
  }, name: 'visibleObjects');

  late final _isSearching = lxComputed(
    () => search().trim().isNotEmpty || filter() != ExplorerFilter.all,
    name: 'explorerIsSearching',
  );

  late final _allBranchesCollapsed = lxComputed(() {
    final branches = session.explorer.children.keys.whereType<String>();
    if (branches.isEmpty) return false;
    final collapsed = collapsedBranches;
    return branches.every(collapsed.contains);
  }, name: 'allBranchesCollapsed');

  late final _relatedEvents = lxComputed(() {
    session.timelineRevision();
    final n = selectedObject;
    if (n == null) return const <LevitEventEnvelope>[];
    final includeChildren = _preferences.includeChildren();
    final item = n.item;
    final ids = item == null
        ? session.explorer
            .familyOf(n, includeChildren && n.collectionKind == null)
        : {item.sourceId};
    final activeFilter = relatedFilter();
    final query = relatedSearch().trim();
    return session.snapshot.events.reversed
        .where((e) =>
            ExplorerModel.related(e, ids, includeChildren: includeChildren) &&
            session.matchesEvent(e, activeFilter, query))
        .toList();
  }, name: 'relatedEvents');

  late final _selectedRelationships = lxComputed<RelationshipViewData>(() {
    session.graphRevision();
    final node = selectedObject;
    if (node == null || node.item != null) {
      return (links: const {}, matches: const []);
    }
    final model = session.explorer;
    final links = <String, Set<String>>{};
    void add(String label, String? id) {
      if (id != null && model.objects.containsKey(id)) {
        (links[label] ??= {}).add(id);
      }
    }

    add('Alias of', model.aliasTarget(node));
    if ((node.reactive != null || node.kind == 'view') &&
        model.objects.containsKey(node.id)) {
      final result = session.snapshot.inspectDependencies(
        anchor: node.id,
        limit: model.objects.length * 3 + 1,
      );
      for (final link in (result['nodes'] as List).whereType<Map>()) {
        final outgoing = link['direction'] == 'outgoing';
        final id = link['id'] as String;
        final relation = switch (link['relation']) {
          'reads' => outgoing ? 'Reads' : 'Read by',
          'observes' => outgoing
              ? (node.family == 'worker' ? 'Triggered by' : 'Observes')
              : (model.objects[id]?.family == 'worker'
                  ? 'Triggers'
                  : 'Observed by'),
          _ => null
        };
        if (relation != null) add(relation, id);
      }
    }
    if (links.isEmpty) {
      return (links: const {}, matches: const []);
    }
    final query = relationSearch().trim().toLowerCase();
    final matches = [
      for (final entry in links.entries)
        for (final id in entry.value)
          if ('${entry.key} ${model.objects[id]!.name} $id'
              .toLowerCase()
              .contains(query))
            (entry.key, model.objects[id]!)
    ];
    return (links: links, matches: matches);
  }, name: 'selectedRelationships');

  /// Branch IDs currently collapsed in the ownership tree.
  Set<String> get collapsedBranches => _collapsedBranches();

  /// Currently selected object, defaulting to the first root scope.
  ExplorerObject? get selectedObject => _selectedObject();

  /// Whether the current producer allows a watch on this non-sensitive scalar.
  /// Older producers can support watches without sending structured previews.
  bool canWatch(LevitReactiveModel reactive) {
    final snapshot = session.snapshot;
    if (reactive.isSensitive || !snapshot.supportsInspection) return false;
    final preview = reactive.structuredValue;
    return preview == null
        ? !snapshot.supportsReactiveDetails
        : isLevitScalar(preview['value']);
  }

  /// Flattened visible tree rows matching the active search and filter.
  List<(ExplorerObject, int)> get visibleObjects => _visibleObjects();

  /// Whether any search query or non-default filter is active.
  bool get isSearching => _isSearching();

  /// Whether every expandable branch in the tree is currently collapsed.
  bool get allBranchesCollapsed => _allBranchesCollapsed();

  /// Retained events related to [selectedObject], filtered by user controls.
  List<LevitEventEnvelope> get relatedEvents => _relatedEvents();

  /// Relationship graph links and filtered matches for [selectedObject].
  RelationshipViewData get selectedRelationships => _selectedRelationships();

  @override
  void onInit() {
    super.onInit();
    LxWorker(session.sessionRevision, (_) => _resetForSession());
    LxWorker(session.refreshRevision, (_) => _reconcileAfterRefresh());
  }

  void _resetForSession() {
    Levit.batch(() {
      selection.value = null;
      _clearDetailSearch();
      detailOnMobile.value = false;
      _branchExpansion.clear();
    });
  }

  void _reconcileAfterRefresh() {
    final currentId = selection.value;
    if (currentId != null && !session.explorer.objects.containsKey(currentId)) {
      Levit.batch(() {
        selection.value = null;
        detailOnMobile.value = false;
        _clearDetailSearch();
      });
    }
  }

  void _clearDetailSearch() {
    relationInput.clear();
    relationSearch.value = '';
    relatedInput.clear();
    relatedSearch.value = '';
    relatedFilter.value = null;
  }

  /// Expands or collapses a single branch in the ownership tree.
  void expandBranch(String id, bool expand) => _branchExpansion[id] = expand;

  /// Expands or collapses a branch, clearing active search filters first if needed.
  void toggleBranch(ExplorerObject node, bool currentlyOpen) {
    Levit.batch(() {
      if (isSearching) {
        filterObjects(ExplorerFilter.all);
        for (final parent in session.explorer.path(node)) {
          expandBranch(parent.id, true);
        }
      }
      expandBranch(node.id, !currentlyOpen);
    });
  }

  /// Expands or collapses every branch in the ownership tree.
  void expandAllBranches(bool expand) {
    _branchExpansion.value = {
      for (final id in session.explorer.children.keys.whereType<String>())
        id: expand,
    };
  }

  /// Selects an object in the Explorer, revealing its ancestors and switching tabs if needed.
  void openObject(String id, {bool reveal = true}) {
    Levit.batch(() {
      if (reveal) {
        searchInput.clear();
        search.value = '';
        filter.value = ExplorerFilter.all;
      }
      final target = session.explorer.objects[id];
      if (target != null) {
        for (final parent in session.explorer.path(target)) {
          if (parent.id != id) expandBranch(parent.id, true);
        }
      }
      if (selection.value != id) {
        _clearDetailSearch();
      }
      selection.value = id;
      _navigation.openExplorerFromCurrentTab();
      detailOnMobile.value = true;
    });
  }

  /// Applies an [ExplorerFilter], selecting the first match when non-default.
  void filterObjects(ExplorerFilter nextFilter) {
    Levit.batch(() {
      searchInput.clear();
      search.value = '';
      filter.value = nextFilter;
      if (nextFilter != ExplorerFilter.all) {
        final model = session.explorer;
        final first = model.objects.values
            .where(
              (n) => model.matches(
                n,
                nextFilter,
                _preferences.highListenerThreshold(),
              ),
            )
            .firstOrNull;
        if (first != null) openObject(first.id, reveal: false);
      }
      _navigation.activeTabIndex.value = 0;
      detailOnMobile.value = false;
    });
  }

  /// Clears the object tree search query and input field.
  void clearSearch() {
    searchInput.clear();
    search.value = '';
  }

  /// Clears the relationship search query and input field.
  void clearRelationSearch() {
    relationInput.clear();
    relationSearch.value = '';
  }

  /// Clears the related-events search query and input field.
  void clearRelatedSearch() {
    relatedInput.clear();
    relatedSearch.value = '';
  }

  /// Compact inline preview string for reactive and collection-item tree rows.
  String? inlinePreviewOf(ExplorerObject node) {
    final item = node.item;
    if (item != null) {
      if (node.collectionKind != null) return null;
      final raw = item.value;
      final formatted = raw is String ? '"$raw"' : '$raw';
      return '= $formatted';
    }
    final r = node.reactive;
    if (r == null) return null;
    if (r.isSensitive) return '= ***';
    final preview = r.structuredValue;
    final value = preview?['value'];
    if (r.reactiveKind == 'worker') {
      if (r.workerStatisticsEnabled == false) return null;
      if (value is Map && value['runCount'] != null) {
        final runs = value['runCount'];
        return '= $runs ${runs == 1 ? 'run' : 'runs'}';
      }
      return null;
    }
    if (node.collectionKind != null) return null;
    if (value is List || value is Map) return null;
    final raw = preview != null ? '$value' : r.value?.toString();
    if (raw == null || raw.isEmpty) return null;
    return '= $raw';
  }

  /// Closes the narrow-viewport detail pane to return to the state tree.
  void closeMobileDetail() => detailOnMobile.value = false;

  /// Switches to Explorer tree view and focuses the object search input.
  void focusSearch() {
    Levit.batch(() {
      _navigation.activeTabIndex.value = 0;
      detailOnMobile.value = false;
    });
    searchFocus.requestFocus();
  }
}
