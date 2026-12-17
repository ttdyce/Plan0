import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../live_activity_service.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/bus_ui.dart';
import '../widgets/eta_card.dart';
import 'route_stop_picker_screen.dart';

/// Home screen showing pinned stops with live ETAs and pinned routes.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.catalog,
    required this.service,
    required this.homeStore,
    required this.active,
    this.editing = false,
    required this.onOpenRoute,
    required this.onGoToSearch,
    this.onAddStop,
    this.onFetchingChanged,
    this.liveActivityController,
  });

  final CachedData<Catalog> catalog;
  final BusService service;
  final HomeStore homeStore;
  final bool active;
  final bool editing;
  final void Function(BusRoute route, RouteStop? stop) onOpenRoute;
  final VoidCallback onGoToSearch;
  final VoidCallback? onAddStop;
  final ValueChanged<bool>? onFetchingChanged;
  final LiveActivityController? liveActivityController;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _refreshController = EtaRefreshController();
  bool _liveActivitySupported = false;

  @override
  void initState() {
    super.initState();
    _refreshController.isFetching.addListener(_onFetchingChanged);
    widget.onFetchingChanged?.call(_refreshController.isFetching.value);
    _liveActivitySupported =
        widget.liveActivityController?.isSupported ?? false;
    widget.liveActivityController?.addListener(_onLiveActivityChanged);
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onFetchingChanged != widget.onFetchingChanged) {
      widget.onFetchingChanged?.call(_refreshController.isFetching.value);
    }
    if (oldWidget.liveActivityController != widget.liveActivityController) {
      oldWidget.liveActivityController?.removeListener(_onLiveActivityChanged);
      _liveActivitySupported =
          widget.liveActivityController?.isSupported ?? false;
      widget.liveActivityController?.addListener(_onLiveActivityChanged);
    }
  }

  void _onLiveActivityChanged() {
    final supported = widget.liveActivityController?.isSupported ?? false;
    if (supported != _liveActivitySupported && mounted) {
      setState(() => _liveActivitySupported = supported);
    }
  }

  void _onFetchingChanged() {
    widget.onFetchingChanged?.call(_refreshController.isFetching.value);
  }

  @override
  void dispose() {
    widget.liveActivityController?.removeListener(_onLiveActivityChanged);
    _refreshController.isFetching.removeListener(_onFetchingChanged);
    _refreshController.dispose();
    super.dispose();
  }

  void _openStopPicker(BuildContext context) {
    final onAddStop = widget.onAddStop;
    if (onAddStop != null) {
      onAddStop();
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (context) => RouteStopPickerScreen(
            catalog: widget.catalog,
            service: widget.service,
            homeStore: widget.homeStore,
          ),
        ),
      ),
    );
  }

  void _showSnackBar(
    BuildContext context,
    String message, {
    SnackBarAction? action,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message), action: action));
  }

  Widget _reorderProxyDecorator(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(animation.value);
        final elevation = lerpDouble(0, 6, t) ?? 0;
        return Material(
          elevation: elevation,
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: child,
        );
      },
      child: child,
    );
  }

  Widget _buildEmptyState(BuildContext context, List<String> warnings) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 32).clamp(0, double.infinity),
            ),
            child: Column(
              mainAxisAlignment: warnings.isEmpty
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final warning in warnings) DataNotice(message: warning),
                if (warnings.isNotEmpty) const SizedBox(height: 24),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Card(
                      color: tokens.cardSurface,
                      elevation: 0,
                      surfaceTintColor: Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(color: tokens.cardBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 28,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: tokens.kmbAccent.withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.directions_bus_outlined,
                                size: 34,
                                color: tokens.kmbAccent,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '尚未新增常用站點',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '選擇日常乘搭的路線和站點以查看實時到站時間，亦可於「搜尋」置頂常用路線或站點。',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textSecondary,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: () => _openStopPicker(context),
                                  icon: const Icon(Icons.add),
                                  label: const Text('新增常用站點'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: widget.onGoToSearch,
                                  icon: const Icon(Icons.search),
                                  label: const Text('搜尋路線'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader(BuildContext context, {required String title}) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(
        color: tokens.textPrimary,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _buildStopGroupHeader(
    BuildContext context,
    PinnedStopGroup group,
    HomeGroupBy groupBy,
  ) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final Widget content;
    switch (groupBy) {
      case HomeGroupBy.stop:
        final stopInfo = widget.catalog.data.stopsById[group.key];
        if (stopInfo == null) {
          content = _buildSectionHeader(context, title: '未能辨識的站點');
        } else {
          content = Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                stopInfo.displayName,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (stopInfo.stopCode case final String code)
                StopCodeBadge(code: code),
            ],
          );
        }
      case HomeGroupBy.route:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            RouteBadge(number: group.key, compact: true),
            const SizedBox(width: 8),
            Text(
              '${group.items.length} 個站點',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        );
      case HomeGroupBy.none:
        content = const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: content,
    );
  }

  Widget _wrapDismissible({
    required Key dismissKey,
    required VoidCallback onDismissed,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Dismissible(
        key: dismissKey,
        direction: DismissDirection.endToStart,
        background: const SizedBox.shrink(),
        secondaryBackground: Container(
          decoration: BoxDecoration(
            color: tokens.freshnessStale,
            borderRadius: BorderRadius.circular(18),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_outline, color: tokens.onOperatorAccent),
              const SizedBox(width: 6),
              Text(
                '移除',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: tokens.onOperatorAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        onUpdate: (details) {
          if (details.reached != details.previousReached) {
            AppHaptics.swipeThreshold();
          }
        },
        onDismissed: (_) => onDismissed(),
        child: child,
      ),
    );
  }

  Widget _buildStaleCard(
    BuildContext context, {
    required String message,
    required VoidCallback onRemove,
  }) {
    final tokens = BusTrackerTheme.of(context);
    return Card(
      color: tokens.cardSurface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tokens.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(message, style: TextStyle(color: tokens.textPrimary)),
            ),
            const SizedBox(width: 8),
            TextButton(onPressed: onRemove, child: const Text('移除')),
          ],
        ),
      ),
    );
  }

  Widget _buildPinnedStopItem(
    BuildContext context,
    RouteStop stop,
    int index, {
    required bool canReorder,
    required double maxContentWidth,
    EtaCardLayout layout = EtaCardLayout.routeAndStop,
  }) {
    final tokens = BusTrackerTheme.of(context);
    final route = widget.catalog.data.routesByKey[stop.routeKey];
    final stopInfo = widget.catalog.data.stopsById[stop.stopId];
    final removeMessage = route != null && stopInfo != null
        ? '已移除 ${route.number}（${stopInfo.displayName}）'
        : '已移除站點 ${stop.number}';

    void removeStop() {
      AppHaptics.remove();
      unawaited(widget.homeStore.removeStop(stop));
      _showSnackBar(
        context,
        removeMessage,
        action: SnackBarAction(
          label: '復原',
          onPressed: () {
            AppHaptics.undo();
            unawaited(widget.homeStore.insertStop(index, stop));
          },
        ),
      );
    }

    final Widget card;
    if (route == null || stopInfo == null) {
      card = _buildStaleCard(
        context,
        message:
            '未能找到常用站點：${stop.number}（${stop.direction.label}，'
            '班次 ${stop.serviceType}）\n${stop.stopId}\n請更新路線資料或移除此項目。',
        onRemove: removeStop,
      );
    } else {
      card = EtaCard(
        key: ValueKey(stop.key),
        route: route,
        stop: stop,
        stopName: stopInfo.name,
        service: widget.service,
        active: widget.active,
        layout: layout,
        refreshController: _refreshController,
        maxContentWidth: maxContentWidth,
        liveActivityController: widget.liveActivityController,
        showLiveActivityButton: !widget.editing,
        onTap: widget.editing ? null : () => widget.onOpenRoute(route, stop),
        trailing: widget.editing
            ? IconButton(
                tooltip: '移除站點',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(
                  Icons.delete_outline,
                  size: 22,
                  color: tokens.freshnessStale,
                ),
                onPressed: removeStop,
              )
            : null,
      );
    }

    final itemContent = Padding(
      key: canReorder ? null : ValueKey('home-stop-${stop.key}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: _wrapDismissible(
        dismissKey: ValueKey('dismiss-stop-${stop.key}'),
        onDismissed: removeStop,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.editing && canReorder)
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(Icons.drag_handle, color: tokens.textSecondary),
                ),
              ),
            Expanded(key: ValueKey('card-slot-stop-${stop.key}'), child: card),
          ],
        ),
      ),
    );

    if (!canReorder) {
      return itemContent;
    }

    return ReorderableDelayedDragStartListener(
      key: ValueKey('home-stop-${stop.key}'),
      index: index,
      enabled: !widget.editing,
      child: itemContent,
    );
  }

  Widget _buildPinnedRouteItem(
    BuildContext context,
    PinnedRoute pinned,
    int index, {
    required bool canReorder,
  }) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final route = widget.catalog.data.routesByKey[pinned.routeKey];

    void removeRoute() {
      AppHaptics.remove();
      unawaited(widget.homeStore.removeRoute(pinned));
      _showSnackBar(
        context,
        '已移除路線 ${pinned.number}',
        action: SnackBarAction(
          label: '復原',
          onPressed: () {
            AppHaptics.undo();
            unawaited(widget.homeStore.insertRoute(index, pinned));
          },
        ),
      );
    }

    final Widget card;
    if (route == null) {
      card = _buildStaleCard(
        context,
        message:
            '未能找到置頂路線：${pinned.number}（${pinned.direction.label}，'
            '班次 ${pinned.serviceType}）\n請更新路線資料或移除此項目。',
        onRemove: removeRoute,
      );
    } else {
      card = Card(
        color: tokens.cardSurface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: tokens.cardBorder),
        ),
        child: InkWell(
          onTap: widget.editing ? null : () => widget.onOpenRoute(route, null),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    RouteBadge(number: route.number),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '往 ${route.destination}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (widget.editing)
                      IconButton(
                        tooltip: '移除路線',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 22,
                          color: tokens.freshnessStale,
                        ),
                        onPressed: removeRoute,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${route.origin} → ${route.destination}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    MetaChip(label: route.direction.label),
                    MetaChip(label: route.serviceLabel),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ReorderableDelayedDragStartListener(
      key: ValueKey('home-route-${pinned.key}'),
      index: index,
      enabled: !widget.editing && canReorder,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _wrapDismissible(
          dismissKey: ValueKey('dismiss-route-${pinned.key}'),
          onDismissed: removeRoute,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.editing && canReorder)
                ReorderableDragStartListener(
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Icon(Icons.drag_handle, color: tokens.textSecondary),
                  ),
                ),
              Expanded(
                key: ValueKey('card-slot-route-${pinned.key}'),
                child: card,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.homeStore,
      builder: (context, _) {
        if (!widget.homeStore.loaded) {
          return const Center(child: CircularProgressIndicator());
        }
        final warnings = <String>[
          if (widget.catalog.warning case final String warning) warning,
          if (widget.homeStore.warning case final String warning) warning,
        ];
        if (widget.homeStore.isEmpty) {
          return _buildEmptyState(context, warnings);
        }
        final pinnedStops = widget.homeStore.pinnedStops;
        final pinnedRoutes = widget.homeStore.pinnedRoutes;
        final groupBy = widget.homeStore.groupBy;
        final isGrouped = groupBy != HomeGroupBy.none;
        final canReorderStops = !isGrouped && pinnedStops.length > 1;
        final stopGroups = isGrouped
            ? groupPinnedStops(pinnedStops, groupBy)
            : const <PinnedStopGroup>[];
        return LayoutBuilder(
          builder: (context, constraints) {
            final dragHandleWidth = widget.editing && canReorderStops
                ? 32.0
                : 0.0;
            final innerPadding = (widget.editing || _liveActivitySupported)
                ? 29.0
                : 35.0;
            final maxContentWidth =
                (constraints.maxWidth -
                        32.0 -
                        dragHandleWidth -
                        8.0 -
                        innerPadding)
                    .clamp(0.0, double.infinity)
                    .toDouble();
            return RefreshIndicator(
              onRefresh: () {
                AppHaptics.refresh();
                return _refreshController.refresh();
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0) {
                    if (notification is ScrollStartNotification) {
                      _refreshController.setScrolling(true);
                    } else if (notification is ScrollEndNotification) {
                      _refreshController.setScrolling(false);
                    }
                  }
                  return false;
                },
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (warnings.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final warning in warnings)
                                DataNotice(message: warning),
                            ],
                          ),
                        ),
                      ),
                    if (pinnedStops.isNotEmpty)
                      if (!isGrouped)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            warnings.isEmpty ? 16 : 12,
                            16,
                            0,
                          ),
                          sliver: SliverReorderableList(
                            itemCount: pinnedStops.length,
                            onReorderStart: (_) => AppHaptics.dragPickup(),
                            onReorderItem: (oldIndex, newIndex) {
                              if (oldIndex != newIndex) {
                                AppHaptics.dragDrop();
                              }
                              unawaited(
                                widget.homeStore.reorderStops(
                                  oldIndex,
                                  newIndex,
                                ),
                              );
                            },
                            proxyDecorator: _reorderProxyDecorator,
                            itemBuilder: (context, index) =>
                                _buildPinnedStopItem(
                                  context,
                                  pinnedStops[index],
                                  index,
                                  canReorder: canReorderStops,
                                  maxContentWidth: maxContentWidth,
                                ),
                          ),
                        )
                      else ...[
                        for (var g = 0; g < stopGroups.length; g++) ...[
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              g == 0 ? (warnings.isEmpty ? 4 : 0) : 0,
                              16,
                              0,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: _buildStopGroupHeader(
                                context,
                                stopGroups[g],
                                groupBy,
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverList.builder(
                              itemCount: stopGroups[g].items.length,
                              itemBuilder: (context, itemIdx) {
                                final item = stopGroups[g].items[itemIdx];
                                final cardLayout = groupBy == HomeGroupBy.stop
                                    ? EtaCardLayout.routeOnly
                                    : EtaCardLayout.stopAndDestination;
                                return _buildPinnedStopItem(
                                  context,
                                  item.stop,
                                  item.originalIndex,
                                  canReorder: false,
                                  maxContentWidth: maxContentWidth,
                                  layout: cardLayout,
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    if (pinnedRoutes.isNotEmpty) ...[
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          pinnedStops.isNotEmpty
                              ? 12
                              : (warnings.isEmpty ? 16 : 12),
                          16,
                          8,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _buildSectionHeader(context, title: '置頂路線'),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverReorderableList(
                          itemCount: pinnedRoutes.length,
                          onReorderStart: (_) => AppHaptics.dragPickup(),
                          onReorderItem: (oldIndex, newIndex) {
                            if (oldIndex != newIndex) {
                              AppHaptics.dragDrop();
                            }
                            unawaited(
                              widget.homeStore.reorderRoutes(
                                oldIndex,
                                newIndex,
                              ),
                            );
                          },
                          proxyDecorator: _reorderProxyDecorator,
                          itemBuilder: (context, index) =>
                              _buildPinnedRouteItem(
                                context,
                                pinnedRoutes[index],
                                index,
                                canReorder: pinnedRoutes.length > 1,
                              ),
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(
                      child: SizedBox(height: widget.editing ? 16 : 88),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
