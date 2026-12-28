import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:levit_flutter/levit_flutter.dart';
import '../data/repository.dart';
import '../data/work_order.dart';
import '../inspection/editor.dart';
import '../inspection/page.dart';
import '../lab/lab.dart';
import '../photos/images.dart';
import '../reports/page.dart';
import 'workspace.dart';

class WorkspacePage extends LView<WorkspaceController> {
  const WorkspacePage({super.key});
  @override
  Widget buildView(BuildContext context, WorkspaceController c) => Scaffold(
    appBar: AppBar(
      backgroundColor: const Color(0xff183830),
      foregroundColor: Colors.white,
      title: const Row(
        children: [
          Icon(Icons.assignment_outlined),
          SizedBox(width: 10),
          Text('Field Desk'),
        ],
      ),
      actions: [
        if (kDebugMode)
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: () => openLab(context),
            icon: const Icon(Icons.science_outlined),
            label: const Text('Debug lab'),
          ),
      ],
    ),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: c.reports() ? const ReportsPage() : const OrdersPage(),
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: c.reports() ? 1 : 0,
      onDestinationSelected: (v) => c.reports.value = v == 1,
      destinations: const [
        NavigationDestination(icon: Icon(Icons.list_alt), label: 'Work orders'),
        NavigationDestination(
          icon: Icon(Icons.summarize_outlined),
          label: 'Reports',
        ),
      ],
    ),
  );
}

class OrdersPage extends LView<WorkspaceController> {
  const OrdersPage({super.key});
  @override
  Widget buildView(BuildContext context, WorkspaceController c) {
    final rows = c.visible();
    final snapshot = c.orderSnapshots.status;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Work orders', style: Theme.of(context).textTheme.headlineLarge),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            '${c.orders.length} orders   /   ${c.closedCount()} closed   /   ${c.selected.length} selected',
          ),
        ),
        TextFormField(
          initialValue: c.search(),
          onChanged: (v) => c.search.value = v,
          decoration: const InputDecoration(
            labelText: 'Find work orders',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        const SizedBox(height: 16),
        if (snapshot.isWaiting) const LinearProgressIndicator(),
        if (snapshot.errorOrNull case final Object error)
          Text(error.toString()),
        if (rows.isEmpty && snapshot is LxSuccess)
          const Text('No matching work orders.'),
        for (final order in rows)
          LWatch.value<WorkOrder?>(c.orderEntry(order.id), (current) {
            if (current == null) return const SizedBox.shrink();
            return Card(
              child: ListTile(
                leading: LWatch(
                  () => Checkbox(
                    value: c.selected.contains(current.id),
                    onChanged: (_) => c.toggle(current.id),
                  ),
                ),
                title: Text(current.title),
                subtitle: LWatch(() {
                  final pending = c.photos.forOrder(current.id);
                  final attention = pending.where((j) => j.canRetry).length;
                  return Text(
                    [
                      current.id,
                      current.site,
                      if (pending.length > attention)
                        '${pending.length - attention} preparing',
                      if (attention > 0) '$attention need attention',
                    ].join('   /   '),
                  );
                }),
                trailing: Icon(
                  current.closed
                      ? Icons.check_circle_outline
                      : Icons.chevron_right,
                ),
                onTap: () => openInspection(context, current),
              ),
            );
          }, key: ValueKey(order.id)),
      ],
    );
  }
}

Future<void> openInspection(BuildContext context, WorkOrder order) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: RouteSettings(name: 'Inspection/${order.id}'),
      builder: (_) => LRouteScope.async(
        name: 'Inspection ${order.id}',
        configure: (scope) async {
          final repo = scope.find<WorkRepository>();
          final current = await repo.get(order.id),
              note = await repo.note(order.id);
          scope.put(
            () => InspectionController(
              repo,
              current,
              note,
              scope.find<WorkspaceController>().photos,
              scope.find<PhotoResizer>(),
            ),
          );
        },
        loading: (_) =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (context, e) => Scaffold(
          appBar: AppBar(),
          body: Text('Inspection unavailable: $e'),
        ),
        child: const InspectionPage(),
      ),
    ),
  );
}
