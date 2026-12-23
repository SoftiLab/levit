import 'package:levit_flutter/levit_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'benchmark_controller.dart';
import 'results_view.dart';
import 'selection_panel.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, this.onControllerReady});

  final ValueChanged<AppBenchmarkController>? onControllerReady;

  static final store = LevitStore((ref) {
    final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey<ScaffoldState>();
    final hasInitializedDrawer = false.lx;
    final isMobile = false.lx;

    final controller = ref.put(() => AppBenchmarkController());

    // Open the drawer once, when the layout first becomes narrow. The width is
    // written during build, so wait for the scaffold to mount.
    ref.own(
      LxWorker(isMobile, (narrow) {
        if (!narrow || hasInitializedDrawer.value) return;
        hasInitializedDrawer.value = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          scaffoldKey.currentState?.openEndDrawer();
        });
      }),
    );

    return (
      scaffoldKey: scaffoldKey,
      hasInitializedDrawer: hasInitializedDrawer,
      isMobile: isMobile,
      controller: controller,
    );
  });

  @override
  Widget build(BuildContext context) {
    return LScopedView.store(
      store,
      configure: (scope) =>
          onControllerReady?.call(store.findIn(scope).controller),
      builder: (context, state) => LayoutBuilder(
        builder: (context, constraints) {
          state.isMobile.value = constraints.maxWidth < 800;
          final isMobile = state.isMobile.value;

          return Scaffold(
            key: state.scaffoldKey,
            appBar: AppBar(
              title: const Text('Levit Benchmarks'),
              actions: [
                if (isMobile)
                  IconButton(
                    icon: const Icon(Icons.settings),
                    onPressed: () =>
                        state.scaffoldKey.currentState?.openEndDrawer(),
                  ),
                if (isMobile)
                  IconButton(
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () =>
                        state.scaffoldKey.currentState?.openEndDrawer(),
                  ),
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: 'Copy Results',
                  onPressed: () => state.controller.copyResults(),
                ),
                IconButton(
                  icon: const Icon(Icons.data_object),
                  tooltip: 'Copy JSON with raw samples',
                  onPressed: () => state.controller.copyResults(json: true),
                ),
              ],
            ),
            // Use EndDrawer for settings on Mobile to avoid conflict with potential nav drawer
            endDrawer: isMobile
                ? BenchmarkSelectionPanel(
                    controller: state.controller,
                    isInDrawer: true,
                  )
                : null,
            body: Row(
              children: [
                if (!isMobile)
                  SizedBox(
                    width: 380,
                    child: Card(
                      margin: const EdgeInsets.all(8),
                      child: BenchmarkSelectionPanel(
                        controller: state.controller,
                      ),
                    ),
                  ),
                Expanded(
                  child: Card(
                    margin: const EdgeInsets.all(
                      8,
                    ).copyWith(left: isMobile ? 8 : 0),
                    child: BenchmarkResultsView(
                      controller: state.controller,
                      showProgress: isMobile,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
