import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../live_activity_service.dart';
import '../location_service.dart';
import '../models.dart';
import '../theme.dart';
import '../watch_sync_service.dart';
import '../widgets/bus_ui.dart';
import '../widgets/eta_sound_wave_bar.dart';
import 'home_screen.dart';
import 'nearby_screen.dart';
import 'route_details_screen.dart';
import 'route_stop_picker_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class _TabNavigatorObserver extends NavigatorObserver {
  _TabNavigatorObserver({required this.onHasSubRouteChanged});

  final ValueChanged<bool> onHasSubRouteChanged;
  final List<Route<dynamic>> _pageRoutes = <Route<dynamic>>[];
  bool _hasSubRoute = false;

  void _sync() {
    final next = _pageRoutes.length > 1;
    if (_hasSubRoute != next) {
      _hasSubRoute = next;
      onHasSubRouteChanged(next);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) {
      _pageRoutes.add(route);
      _sync();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) {
      _pageRoutes.remove(route);
      _sync();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute<dynamic>) {
      _pageRoutes.remove(route);
      _sync();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute is PageRoute<dynamic>) {
      final index = _pageRoutes.indexOf(oldRoute);
      if (index >= 0) {
        if (newRoute is PageRoute<dynamic>) {
          _pageRoutes[index] = newRoute;
        } else {
          _pageRoutes.removeAt(index);
        }
        _sync();
        return;
      }
    }
    if (newRoute is PageRoute<dynamic>) {
      _pageRoutes.add(newRoute);
      _sync();
    }
  }
}

class _TabRootScope extends InheritedWidget {
  _TabRootScope({
    required this.catalog,
    required this.activeTab,
    required List<bool> tabHasSubRoute,
    required this.editingHome,
    required this.searchFocusRequest,
    required super.child,
  }) : tabHasSubRoute = List<bool>.unmodifiable(tabHasSubRoute);

  final CachedData<Catalog> catalog;
  final int activeTab;
  final List<bool> tabHasSubRoute;
  final bool editingHome;
  final int searchFocusRequest;

  static _TabRootScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_TabRootScope>();
    assert(scope != null, 'No _TabRootScope found in context');
    return scope!;
  }

  @override
  bool updateShouldNotify(_TabRootScope oldWidget) {
    return catalog != oldWidget.catalog ||
        activeTab != oldWidget.activeTab ||
        editingHome != oldWidget.editingHome ||
        searchFocusRequest != oldWidget.searchFocusRequest ||
        !listEquals(tabHasSubRoute, oldWidget.tabHasSubRoute);
  }
}

/// Top-level tabbed shell coordinating the nearby, home, and search tabs.
class TrackerShell extends StatefulWidget {
  const TrackerShell({
    super.key,
    required this.service,
    required this.homeStore,
    this.locationService,
    this.liveActivityController,
  });

  final BusService service;
  final HomeStore homeStore;
  final LocationService? locationService;
  final LiveActivityController? liveActivityController;

  @override
  State<TrackerShell> createState() => _TrackerShellState();
}

class _TrackerShellState extends State<TrackerShell> {
  static const _tabNearby = 0;
  static const _tabHome = 1;
  static const _tabSearch = 2;

  late Future<CachedData<Catalog>> _catalog;
  CachedData<Catalog>? _loadedCatalog;
  late final LocationService _locationService;
  final _searchController = TextEditingController();
  final ValueNotifier<bool> _nearbyFetching = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _homeFetching = ValueNotifier<bool>(false);
  final WatchSyncService _watchSyncService = WatchSyncService();

  final List<GlobalKey<NavigatorState>> _tabNavigatorKeys = List.generate(
    3,
    (_) => GlobalKey<NavigatorState>(),
  );
  final List<ValueNotifier<bool>> _tabActiveNotifiers = [
    ValueNotifier<bool>(false),
    ValueNotifier<bool>(true),
    ValueNotifier<bool>(false),
  ];
  late final List<_TabNavigatorObserver> _tabObservers;
  final List<bool> _tabHasSubRoute = [false, false, false];

  int _tab = _tabHome;
  bool _editingHome = false;
  int _searchFocusRequest = 0;
  late bool _homeEmpty;
  bool _pendingOpenScheduled = false;

  @override
  void initState() {
    super.initState();
    _tabObservers = List.generate(
      3,
      (index) => _TabNavigatorObserver(
        onHasSubRouteChanged: (hasSubRoute) =>
            _setTabHasSubRoute(index, hasSubRoute),
      ),
    );
    _catalog = _loadCatalog();
    _locationService = widget.locationService ?? const LocationService();
    _homeEmpty = widget.homeStore.isEmpty;
    widget.homeStore.addListener(_onHomeStoreChanged);
    widget.liveActivityController?.addListener(_onLiveActivityChanged);
  }

  @override
  void didUpdateWidget(TrackerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveActivityController != widget.liveActivityController) {
      oldWidget.liveActivityController?.removeListener(_onLiveActivityChanged);
      widget.liveActivityController?.addListener(_onLiveActivityChanged);
      _schedulePendingOpenStop();
    }
  }

  @override
  void dispose() {
    widget.liveActivityController?.removeListener(_onLiveActivityChanged);
    widget.homeStore.removeListener(_onHomeStoreChanged);
    _searchController.dispose();
    _nearbyFetching.dispose();
    _homeFetching.dispose();
    for (final notifier in _tabActiveNotifiers) {
      notifier.dispose();
    }
    super.dispose();
  }

  void _setTabHasSubRoute(int tabIndex, bool hasSubRoute) {
    if (!mounted || _tabHasSubRoute[tabIndex] == hasSubRoute) return;
    void apply() {
      if (!mounted || _tabHasSubRoute[tabIndex] == hasSubRoute) return;
      setState(() {
        _tabHasSubRoute[tabIndex] = hasSubRoute;
      });
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  void _syncTabActiveNotifiers() {
    for (var i = 0; i < _tabActiveNotifiers.length; i++) {
      final active = i == _tab;
      if (_tabActiveNotifiers[i].value != active) {
        _tabActiveNotifiers[i].value = active;
      }
    }
  }

  Future<CachedData<Catalog>> _loadCatalog({bool forceRefresh = false}) {
    late final Future<CachedData<Catalog>> future;
    future = widget.service.loadCatalog(forceRefresh: forceRefresh).then((
      cached,
    ) {
      if (mounted && identical(_catalog, future)) {
        _loadedCatalog = cached;
        _syncPinnedStopsToWatch();
        _schedulePendingOpenStop();
      }
      return cached;
    });
    return future;
  }

  void _onLiveActivityChanged() {
    if (widget.liveActivityController?.pendingOpenStop != null) {
      _schedulePendingOpenStop();
    }
  }

  void _schedulePendingOpenStop() {
    if (!mounted ||
        _pendingOpenScheduled ||
        _loadedCatalog == null ||
        widget.liveActivityController?.pendingOpenStop == null) {
      return;
    }
    _pendingOpenScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingOpenScheduled = false;
      _consumeAndOpenPendingStop();
    });
  }

  void _consumeAndOpenPendingStop() {
    if (!mounted) return;
    final catalog = _loadedCatalog;
    final controller = widget.liveActivityController;
    if (catalog == null || controller == null) return;
    final tabNav = _tabNavigatorKeys[_tab].currentState;
    if (tabNav == null) {
      _schedulePendingOpenStop();
      return;
    }
    final stop = controller.takePendingOpenStop();
    if (stop == null) return;
    final route = catalog.data.routesByKey[stop.routeKey];
    if (route == null) return;

    FocusScope.of(context).unfocus();
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      rootNav.popUntil((r) => r.isFirst);
    }
    if (tabNav.canPop()) {
      tabNav.popUntil((r) => r.isFirst);
    }
    unawaited(_openRoute(_tab, route, catalog, initialStop: stop));
  }

  void _setTabFetching(ValueNotifier<bool> notifier, bool fetching) {
    if (!mounted || notifier.value == fetching) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (notifier.value != fetching) {
          notifier.value = fetching;
        }
      });
      return;
    }
    notifier.value = fetching;
  }

  void _syncPinnedStopsToWatch() {
    final catalog = _loadedCatalog;
    if (catalog == null || !widget.homeStore.loaded) return;
    unawaited(
      _watchSyncService.syncPinnedStops(
        pinnedStops: widget.homeStore.pinnedStops,
        catalog: catalog.data,
      ),
    );
  }

  void _onHomeStoreChanged() {
    _syncPinnedStopsToWatch();
    final nextEmpty = widget.homeStore.isEmpty;
    if ((nextEmpty != _homeEmpty || (_editingHome && nextEmpty)) && mounted) {
      setState(() {
        _homeEmpty = nextEmpty;
        if (nextEmpty) {
          _editingHome = false;
        }
      });
    }
  }

  void _openSearch() {
    final searchNav = _tabNavigatorKeys[_tabSearch].currentState;
    if (searchNav != null && searchNav.canPop()) {
      searchNav.popUntil((r) => r.isFirst);
    }
    setState(() {
      _tab = _tabSearch;
      _syncTabActiveNotifiers();
      _editingHome = false;
      _searchFocusRequest++;
    });
  }

  void _reload() {
    AppHaptics.refresh();
    final catalog = _loadCatalog(forceRefresh: true);
    setState(() {
      _loadedCatalog = null;
      _catalog = catalog;
    });
  }

  Future<void> _openRoute(
    int tabIndex,
    BusRoute route,
    CachedData<Catalog> catalog, {
    RouteStop? initialStop,
  }) async {
    final navigator = _tabNavigatorKeys[tabIndex].currentState;
    if (navigator == null) return;
    if (tabIndex == _tabHome && _editingHome) {
      setState(() => _editingHome = false);
    }
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (context) => RouteDetailsScreen(
          route: route,
          catalog: catalog,
          service: widget.service,
          homeStore: widget.homeStore,
          initialStop: initialStop,
          locationService: _locationService,
          liveActivityController: widget.liveActivityController,
          tabActiveListenable: _tabActiveNotifiers[tabIndex],
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    FocusScope.of(context).unfocus();
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(builder: (context) => const SettingsScreen()),
    );
  }

  Future<void> _openStopPicker(CachedData<Catalog> catalog) async {
    final navigator = _tabNavigatorKeys[_tabHome].currentState;
    if (navigator == null) return;
    setState(() => _editingHome = false);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (context) => RouteStopPickerScreen(
          catalog: catalog,
          service: widget.service,
          homeStore: widget.homeStore,
          locationService: _locationService,
        ),
      ),
    );
  }

  Future<void> _confirmClearAll(BuildContext tabContext) async {
    final tokens = BusTrackerTheme.of(tabContext);
    final messenger = ScaffoldMessenger.of(tabContext);
    final confirmed = await showDialog<bool>(
      context: tabContext,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('清除所有置頂項目'),
        content: const Text('確定要移除主頁上所有常用站點及置頂路線嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop<bool>(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop<bool>(true),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.freshnessStale,
              foregroundColor: tokens.onOperatorAccent,
            ),
            child: const Text('全部清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    AppHaptics.clearAll();
    final prevStops = List<RouteStop>.of(widget.homeStore.pinnedStops);
    final prevRoutes = List<PinnedRoute>.of(widget.homeStore.pinnedRoutes);
    setState(() => _editingHome = false);
    unawaited(widget.homeStore.clearAll());
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已清除所有置頂項目'),
        action: SnackBarAction(
          label: '復原',
          onPressed: () {
            AppHaptics.undo();
            unawaited(widget.homeStore.restoreAll(prevStops, prevRoutes));
          },
        ),
      ),
    );
  }

  Widget _buildTabNavigator({
    required int tabIndex,
    required WidgetBuilder rootBuilder,
  }) {
    return ScaffoldMessenger(
      child: Navigator(
        key: _tabNavigatorKeys[tabIndex],
        observers: [_tabObservers[tabIndex]],
        onGenerateInitialRoutes: (navigator, initialRoute) => [
          MaterialPageRoute<void>(builder: rootBuilder),
        ],
      ),
    );
  }

  Widget _buildNearbyTabRoot(BuildContext context) {
    final scope = _TabRootScope.of(context);
    final active =
        scope.activeTab == _tabNearby && !scope.tabHasSubRoute[_tabNearby];
    return Scaffold(
      appBar: AppBar(title: const Text('附近')),
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: NearbyScreen(
                  catalog: scope.catalog,
                  service: widget.service,
                  locationService: _locationService,
                  homeStore: widget.homeStore,
                  active: active,
                  liveActivityController: widget.liveActivityController,
                  onOpenRoute: (route, stop) => unawaited(
                    _openRoute(
                      _tabNearby,
                      route,
                      scope.catalog,
                      initialStop: stop,
                    ),
                  ),
                  onFetchingChanged: (fetching) =>
                      _setTabFetching(_nearbyFetching, fetching),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _nearbyFetching,
                builder: (context, fetching, _) {
                  return EtaSoundWaveBar(active: active && fetching);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeTabRoot(BuildContext context) {
    final scope = _TabRootScope.of(context);
    final tokens = BusTrackerTheme.of(context);
    final active =
        scope.activeTab == _tabHome && !scope.tabHasSubRoute[_tabHome];
    return ListenableBuilder(
      listenable: widget.homeStore,
      builder: (context, _) {
        final hasPins = !widget.homeStore.isEmpty;
        final editing = scope.editingHome && hasPins;
        final groupBy = widget.homeStore.groupBy;
        return Scaffold(
          appBar: AppBar(
            title: const Text('我的'),
            actions: [
              if (editing) ...[
                TextButton(
                  onPressed: () => unawaited(_confirmClearAll(context)),
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.freshnessStale,
                  ),
                  child: const Text('全部清除'),
                ),
                TextButton(
                  onPressed: () {
                    AppHaptics.editToggle();
                    setState(() => _editingHome = false);
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.kmbAccent,
                    textStyle: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  child: const Text('完成'),
                ),
              ] else ...[
                PopupMenuButton<HomeGroupBy>(
                  tooltip: '分組方式',
                  initialValue: groupBy,
                  icon: Icon(
                    groupBy == HomeGroupBy.none
                        ? Icons.layers_outlined
                        : Icons.layers,
                    color: groupBy == HomeGroupBy.none
                        ? null
                        : tokens.kmbAccent,
                  ),
                  onSelected: (value) {
                    AppHaptics.tabSwitch();
                    unawaited(widget.homeStore.setGroupBy(value));
                  },
                  itemBuilder: (context) => [
                    for (final mode in HomeGroupBy.values)
                      PopupMenuItem<HomeGroupBy>(
                        value: mode,
                        child: Row(
                          children: [
                            Icon(
                              switch (mode) {
                                HomeGroupBy.none => Icons.view_list_outlined,
                                HomeGroupBy.stop => Icons.place_outlined,
                                HomeGroupBy.route =>
                                  Icons.directions_bus_outlined,
                              },
                              size: 20,
                              color: mode == groupBy
                                  ? tokens.kmbAccent
                                  : tokens.textSecondary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                mode.label,
                                style: TextStyle(
                                  fontWeight: mode == groupBy
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: mode == groupBy
                                      ? tokens.kmbAccent
                                      : tokens.textPrimary,
                                ),
                              ),
                            ),
                            if (mode == groupBy)
                              Icon(
                                Icons.check,
                                size: 18,
                                color: tokens.kmbAccent,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (hasPins)
                  IconButton(
                    tooltip: '編輯',
                    onPressed: () {
                      AppHaptics.editToggle();
                      setState(() => _editingHome = true);
                    },
                    icon: const Icon(Icons.edit_outlined),
                  ),
                IconButton(
                  tooltip: '設定',
                  onPressed: () {
                    AppHaptics.tabSwitch();
                    unawaited(_openSettings());
                  },
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ],
          ),
          body: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: HomeScreen(
                      catalog: scope.catalog,
                      service: widget.service,
                      homeStore: widget.homeStore,
                      active: active,
                      editing: editing,
                      liveActivityController: widget.liveActivityController,
                      onOpenRoute: (route, stop) => unawaited(
                        _openRoute(
                          _tabHome,
                          route,
                          scope.catalog,
                          initialStop: stop,
                        ),
                      ),
                      onGoToSearch: _openSearch,
                      onAddStop: () =>
                          unawaited(_openStopPicker(scope.catalog)),
                      onFetchingChanged: (fetching) =>
                          _setTabFetching(_homeFetching, fetching),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _homeFetching,
                    builder: (context, fetching, _) {
                      return EtaSoundWaveBar(active: active && fetching);
                    },
                  ),
                ),
              ],
            ),
          ),
          floatingActionButton: hasPins && !editing
              ? FloatingActionButton(
                  tooltip: '新增常用站點',
                  backgroundColor: tokens.kmbAccent,
                  foregroundColor: tokens.onOperatorAccent,
                  onPressed: () => unawaited(_openStopPicker(scope.catalog)),
                  child: const Icon(Icons.add),
                )
              : null,
        );
      },
    );
  }

  Widget _buildSearchTabRoot(BuildContext context) {
    final scope = _TabRootScope.of(context);
    final active =
        scope.activeTab == _tabSearch && !scope.tabHasSubRoute[_tabSearch];
    return Scaffold(
      appBar: AppBar(title: const Text('搜尋')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: SearchScreen(
              catalog: scope.catalog,
              controller: _searchController,
              homeStore: widget.homeStore,
              active: active,
              focusRequest: scope.searchFocusRequest,
              onOpenRoute: (route) =>
                  unawaited(_openRoute(_tabSearch, route, scope.catalog)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CachedData<Catalog>>(
      future: _catalog,
      builder: (context, snapshot) {
        final CachedData<Catalog>? loadedCatalog =
            snapshot.hasData && !snapshot.hasError
            ? snapshot.requireData
            : null;
        final title = switch (_tab) {
          _tabNearby => '附近',
          _tabHome => '我的',
          _ => '搜尋',
        };
        final Widget body;
        if (snapshot.hasError) {
          body = Scaffold(
            appBar: AppBar(title: Text(title)),
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: DataError(
                    message: '未能載入路線資料。\n${snapshot.error}',
                    onRetry: _reload,
                  ),
                ),
              ),
            ),
          );
        } else if (loadedCatalog == null) {
          body = Scaffold(
            appBar: AppBar(title: Text(title)),
            body: const SafeArea(
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        } else {
          body = _TabRootScope(
            catalog: loadedCatalog,
            activeTab: _tab,
            tabHasSubRoute: _tabHasSubRoute,
            editingHome: _editingHome,
            searchFocusRequest: _searchFocusRequest,
            child: IndexedStack(
              index: _tab,
              children: [
                _buildTabNavigator(
                  tabIndex: _tabNearby,
                  rootBuilder: _buildNearbyTabRoot,
                ),
                _buildTabNavigator(
                  tabIndex: _tabHome,
                  rootBuilder: _buildHomeTabRoot,
                ),
                _buildTabNavigator(
                  tabIndex: _tabSearch,
                  rootBuilder: _buildSearchTabRoot,
                ),
              ],
            ),
          );
        }

        return PopScope(
          canPop: loadedCatalog == null || !_tabHasSubRoute[_tab],
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            final nav = _tabNavigatorKeys[_tab].currentState;
            if (nav != null && nav.canPop()) {
              unawaited(nav.maybePop());
            }
          },
          child: Scaffold(
            body: body,
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (index) {
                if (index == _tab) {
                  final nav = _tabNavigatorKeys[index].currentState;
                  if (nav != null && nav.canPop()) {
                    AppHaptics.tabSwitch();
                    FocusScope.of(context).unfocus();
                    nav.popUntil((r) => r.isFirst);
                  } else if (index == _tabSearch) {
                    setState(() => _searchFocusRequest++);
                  }
                  return;
                }
                AppHaptics.tabSwitch();
                FocusScope.of(context).unfocus();
                setState(() {
                  _tab = index;
                  _syncTabActiveNotifiers();
                  if (index != _tabHome) _editingHome = false;
                  if (index == _tabSearch && !_tabHasSubRoute[_tabSearch]) {
                    _searchFocusRequest++;
                  }
                });
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.near_me_outlined),
                  selectedIcon: Icon(Icons.near_me),
                  label: '附近',
                ),
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: '我的',
                ),
                NavigationDestination(icon: Icon(Icons.search), label: '搜尋'),
              ],
            ),
          ),
        );
      },
    );
  }
}
