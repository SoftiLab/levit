part of 'explorer_view.dart';

class _ObjectDetail extends StatelessWidget {
  const _ObjectDetail(this.node, {super.key});
  final ExplorerObject node;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    final explorer = context.levit.find<ExplorerController>();
    final navigation = context.levit.find<InspectorNavigationController>();

    final r = node.reactive;
    final owned =
        session.explorer.children[node.id] ?? const <ExplorerObject>[];
    final path = session.explorer.path(node);
    final item = node.item;

    return ListView(
      key: PageStorageKey(node.id),
      padding: panePadding,
      children: [
        LWatch.value<int?>(
          navigation.explorerReturnTab,
          (tab) => tab == null
              ? const SizedBox.shrink()
              : Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: navigation.returnFromExplorer,
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: Text(
                      tab == 1 ? 'Back to Tasks' : 'Back to Diagnostics',
                    ),
                  ),
                ),
        ),
        if (path.length > 1)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final parent in path.take(path.length - 1)) ...[
                TextButton(
                  onPressed: () => explorer.openObject(parent.id),
                  child: Text(parent.name),
                ),
                const Text('/'),
              ],
              Text(node.name),
            ],
          ),
        _ObjectHeader(node),
        const SizedBox(height: 12),
        Panel(
          item != null
              ? _CollectionItemDetail(item)
              : r == null
                  ? _LifecycleFacts(node, owned)
                  : LWatch(() {
                      session.timelineRevision();
                      return _ReactiveValue(
                        r,
                        collectionKind: node.collectionKind,
                        details: session.snapshot.supportsReactiveDetails,
                        events: session.snapshot.events,
                      );
                    }),
        ),
        if (r != null && !session.snapshot.supportsInspection)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'View subscriptions and typed watches unavailable from this monitor.',
            ),
          ),
        if (session.explorer.progressDetails[node.id] case final entries?)
          ExpansionTile(
            title: const Text('Tagged registration metadata'),
            childrenPadding: panePadding,
            children: [
              const Text(
                'The scope reports opaque tags separately from live registration IDs.',
              ),
              JsonPayload(entries),
            ],
          ),
        if (item == null) const _Relationships(),
        if (r != null) _WatchHistoryButton(r.id),
        _RelatedEvents(
          collectionItem: item != null,
          canIncludeChildren:
              owned.isNotEmpty && item == null && node.collectionKind == null,
        ),
      ],
    );
  }
}

class _ObjectHeader extends StatelessWidget {
  const _ObjectHeader(this.node);
  final ExplorerObject node;

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    final r = node.reactive;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KindBadge(node.family),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  node.item == null
                      ? '${node.kind}  /  ${node.id}'
                      : 'Collection item',
                  style: mono,
                ),
              ),
            ],
          ),
          if (r != null && explorer.canWatch(r))
            OutlinedButton.icon(
              onPressed: () => showWatchDialog(context, r),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add watch'),
            ),
        ],
      ),
      Semantics(
        header: true,
        container: true,
        child: Text(
          node.name,
          style: Theme.of(context)
              .textTheme
              .headlineSmall
              ?.copyWith(fontSize: 24, fontWeight: FontWeight.w700),
        ),
      ),
    ]);
  }
}

class _LifecycleFacts extends StatelessWidget {
  const _LifecycleFacts(this.node, this.owned);
  final ExplorerObject node;
  final List<ExplorerObject> owned;

  @override
  Widget build(BuildContext context) {
    final scope = node.scope;
    final registration = node.registration;
    final meta = node.metadata;
    return FactList({
      if (node.kind == 'view') 'Mount state': 'Mounted',
      if (scope != null) ...{
        'Lifecycle': scope.progress['isClosing'] == true ? 'Closing' : 'Active',
        'Pending initializations': scope.progress.isEmpty
            ? 'Unavailable'
            : scope.pendingInitializations,
        'Registrations': owned
            .where(
              (o) => o.registration != null || o.metadata != null,
            )
            .length,
      },
      if (registration != null || meta != null) ...{
        if (meta?['pendingInitializations'] != null)
          'Pending initializations': meta?['pendingInitializations'],
        if (meta?['ownedInstances'] != null)
          'Owned instances': meta?['ownedInstances'],
        'Registration': registration?.status.name ??
            (meta?['isInstantiated'] == true ? 'active' : 'registered'),
        'Flags': [
          if (registration?.isLazy == true) 'lazy',
          if (registration?.isAsync == true) 'async',
          if (registration?.isFactory == true || meta?['isFactory'] == true)
            'factory',
          if (meta?['permanent'] == true) 'permanent',
          if (registration?.isFactory != true && meta?['isFactory'] != true)
            'singleton',
        ].join(' · '),
        if (meta?['aliasOf'] != null) 'Alias of': meta?['aliasOf'],
      },
    });
  }
}

class _WatchHistoryButton extends StatelessWidget {
  const _WatchHistoryButton(this.reactiveId);
  final int reactiveId;

  @override
  Widget build(BuildContext context) {
    final session = context.levit.find<InspectorSessionController>();
    return LWatch(() {
      session.watchRevision();
      final hasWatch =
          session.watchList?.watches.any((w) => w.reactiveId == reactiveId) ??
              false;
      if (!hasWatch) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: Scaffold.of(context).openEndDrawer,
          icon: const Icon(Icons.visibility_outlined, size: 16),
          label: const Text('Watch history'),
        ),
      );
    });
  }
}

class _RelatedEvents extends StatelessWidget {
  const _RelatedEvents(
      {required this.collectionItem, required this.canIncludeChildren});
  final bool collectionItem;
  final bool canIncludeChildren;

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    final preferences = context.levit.findStore(inspectorPreferencesStore);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(collectionItem ? 'Collection events' : 'Related events'),
      Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (canIncludeChildren)
            LWatch.value<bool>(
              preferences.includeChildren,
              (includeChildren) => FilterChip(
                label: const Text('Include children'),
                selected: includeChildren,
                onSelected: (v) => preferences.includeChildren.value = v,
              ),
            ),
          LWatch.value<String?>(
            explorer.relatedFilter,
            (filter) => EventFilter(
              value: filter,
              onChanged: (v) => explorer.relatedFilter.value = v,
            ),
          ),
          SizedBox(
            width: 196,
            child: ClearableSearchField(
              controller: explorer.relatedInput,
              query: explorer.relatedSearch,
              onChanged: (v) => explorer.relatedSearch.value = v,
              onClear: explorer.clearRelatedSearch,
              labelText: 'Search related events',
            ),
          ),
        ],
      ),
      LWatch(() {
        final related = explorer.relatedEvents;
        if (related.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('No matching retained events.'),
          );
        }
        return Column(
          children: [
            for (final e in related)
              EventRow(e, summary: explorer.session.summarizeEvent(e)),
          ],
        );
      }),
    ]);
  }
}

class _Relationships extends StatelessWidget {
  const _Relationships();

  @override
  Widget build(BuildContext context) {
    final explorer = context.levit.find<ExplorerController>();
    return LWatch(() {
      final data = explorer.selectedRelationships;
      if (data.links.isEmpty) return const SizedBox.shrink();
      final matches = data.matches;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Relationships'),
          ClearableSearchField(
            controller: explorer.relationInput,
            query: explorer.relationSearch,
            onChanged: (v) => explorer.relationSearch.value = v,
            onClear: explorer.clearRelationSearch,
            labelText: 'Search relationships',
            prefixIcon: Icons.search,
          ),
          if (matches.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('No matching relationships.'),
            ),
          for (final label in data.links.keys)
            if (matches.any((m) => m.$1 == label))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 90,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Wrap(
                        spacing: 4,
                        children: [
                          for (final (_, target)
                              in matches.where((m) => m.$1 == label))
                            Semantics(
                              key: ValueKey('$label ${target.id}'),
                              onTap: () => explorer.openObject(target.id),
                              button: true,
                              label: '$label ${target.name}, ${target.id}',
                              excludeSemantics: true,
                              child: TextButton(
                                onPressed: () => explorer.openObject(target.id),
                                child: Text(target.name),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      );
    });
  }
}
