import 'package:levit_flutter/levit_flutter.dart';

import 'inspector_session_controller.dart';

/// Owns top-level tab navigation and cross-tab return history.
class InspectorNavigationController extends LevitController {
  InspectorNavigationController(this._session);

  final InspectorSessionController _session;

  /// Active tab index: 0 = State Explorer, 1 = Tasks, 2 = Diagnostics, 3 = Timeline.
  final activeTabIndex = 0.lx.named('activeTabIndex');

  /// Tab index to return to after jumping into Explorer from Tasks or Diagnostics.
  final explorerReturnTab = LxVar<int?>(null).named('explorerReturnTab');

  @override
  void onInit() {
    super.onInit();
    LxWorker(_session.sessionRevision, (_) {
      explorerReturnTab.value = null;
    });
  }

  /// Switches to a top-level tab and clears any pending return banner.
  void selectTab(int index) {
    Levit.batch(() {
      explorerReturnTab.value = null;
      activeTabIndex.value = index;
    });
  }

  /// Switches to the State Explorer tab, remembering Tasks or Diagnostics as a return target.
  void openExplorerFromCurrentTab() {
    Levit.batch(() {
      if (activeTabIndex.value == 1 || activeTabIndex.value == 2) {
        explorerReturnTab.value = activeTabIndex.value;
      }
      activeTabIndex.value = 0;
    });
  }

  /// Returns to the tab that jumped into the State Explorer.
  void returnFromExplorer() {
    final tab = explorerReturnTab.value;
    if (tab == null) return;
    Levit.batch(() {
      activeTabIndex.value = tab;
      explorerReturnTab.value = null;
    });
  }
}
