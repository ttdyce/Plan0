import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../live_activity_service.dart';
import '../location_service.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/bus_ui.dart';
import '../widgets/eta_card.dart';
import '../widgets/eta_freshness.dart';

class _NearbyStopSection {
  const _NearbyStopSection({required this.nearbyStop, required this.routes});

  final NearbyStop nearbyStop;
  final List<NearbyStopRoute> routes;
}

/// Surrounding tab displaying nearby bus stops with live ETAs and one-tap pinning.
class NearbyScreen extends StatefulWidget {
  const NearbyScreen({
    super.key,
    required this.catalog,
    required this.service,
    required this.locationService,
    required this.homeStore,
    required this.active,
    required this.onOpenRoute,
    this.onFetchingChanged,
    this.liveActivityController,
  });

  final CachedData<Catalog> catalog;
  final BusService service;
  final LocationService locationService;
  final HomeStore homeStore;
  final bool active;
  final void Function(BusRoute route, RouteStop stop) onOpenRoute;
  final ValueChanged<bool>? onFetchingChanged;
  final LiveActivityController? liveActivityController;

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen>
    with WidgetsBindingObserver {
  static const _radiusOptions = <double>[200, 400, 800];
  static const _maxStops = 10;
  static const _locationMaxAge = Duration(seconds: 60);

  double _radiusMeters = 400;
  bool _hasActivated = false;
  bool _foreground = true;
  bool _loading = false;
  bool _etaRefreshing = false;
  bool _reportedFetching = false;
  bool _etaRefreshFailed = false;
  bool _isScrolling = false;
  bool _clockMissedDuringScroll = false;
  LocationSuccess? _location;
  DateTime? _locationAt;
  LocationFailure? _locationFailure;
  List<NearbyStop> _candidateStops = const [];
  List<_NearbyStopSection> _sections = const [];
  DateTime? _updatedAt;
  DateTime? _lastAttemptAt;
  String? _etaError;
  String? _partialWarning;

  int _requestId = 0;
  Timer? _clockTimer;
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  Completer<void>? _inFlight;
  bool _liveActivitySupported = false;

  bool get _shouldPoll =>
      widget.active &&
      _foreground &&
      _location != null &&
      _candidateStops.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _liveActivitySupported =
        widget.liveActivityController?.isSupported ?? false;
    widget.liveActivityController?.addListener(_onLiveActivityChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (widget.active) {
      _activate();
    }
  }

  void _onLiveActivityChanged() {
    final supported = widget.liveActivityController?.isSupported ?? false;
    if (supported != _liveActivitySupported && mounted) {
      setState(() => _liveActivitySupported = supported);
    }
  }

  @override
  void didUpdateWidget(NearbyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.catalog.data != widget.catalog.data && _location != null) {
      if (widget.active) {
        unawaited(_loadStopsForLocation(_location!, clearExisting: false));
      } else {
        _locationAt = null;
      }
    }
    if (!oldWidget.active && widget.active) {
      _activate();
    } else if (oldWidget.active && !widget.active) {
      _stopTimers();
    }
    if (oldWidget.onFetchingChanged != widget.onFetchingChanged) {
      _reportedFetching = widget.active && _etaRefreshing;
      widget.onFetchingChanged?.call(_reportedFetching);
    } else {
      _syncFetching();
    }
    if (oldWidget.liveActivityController != widget.liveActivityController) {
      oldWidget.liveActivityController?.removeListener(_onLiveActivityChanged);
      _liveActivitySupported =
          widget.liveActivityController?.isSupported ?? false;
      widget.liveActivityController?.addListener(_onLiveActivityChanged);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _stopTimers();
      return;
    }
    if (!widget.active) return;

    final failure = _locationFailure;
    if (failure != null &&
        (failure.kind == LocationFailureKind.serviceDisabled ||
            failure.kind == LocationFailureKind.permissionDeniedForever)) {
      unawaited(_locateAndLoad(requestPermission: false));
      return;
    }
    _resumePolling();
  }

  @override
  void dispose() {
    widget.liveActivityController?.removeListener(_onLiveActivityChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopTimers();
    _clockTick.dispose();
    _requestId++;
    _completeInFlight();
    if (_reportedFetching) {
      _reportedFetching = false;
      widget.onFetchingChanged?.call(false);
    }
    super.dispose();
  }

  void _syncFetching() {
    final fetching = widget.active && _etaRefreshing;
    if (_reportedFetching == fetching) return;
    _reportedFetching = fetching;
    widget.onFetchingChanged?.call(fetching);
  }

  void _activate() {
    if (!_hasActivated) {
      _hasActivated = true;
      unawaited(_locateAndLoad());
      return;
    }
    final failure = _locationFailure;
    if (_location == null && failure != null) {
      final autoRecheck =
          failure.kind == LocationFailureKind.serviceDisabled ||
          failure.kind == LocationFailureKind.permissionDeniedForever;
      if (autoRecheck) {
        unawaited(_locateAndLoad(requestPermission: false));
      }
      return;
    }
    _resumePolling();
  }

  EtaFreshnessState _evaluateFreshness([DateTime? now]) {
    return EtaFreshnessState.evaluate(
      now: now ?? widget.service.now(),
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      loading: _loading || _etaRefreshing,
      hasError: _etaRefreshFailed || _etaError != null,
    );
  }

  void _onFreshnessTick([DateTime? currentTime]) {
    if (!mounted || !_shouldPoll || _isScrolling) return;
    final now = currentTime ?? widget.service.now();
    if (!_evaluateFreshness(now).shouldAutoRefetch) return;
    final locationAt = _locationAt;
    if (locationAt == null || now.difference(locationAt) >= _locationMaxAge) {
      unawaited(_locateAndLoad(background: true));
    } else {
      unawaited(_refreshEtas());
    }
  }

  void _onScrollEnd() {
    if (!_isScrolling) return;
    _isScrolling = false;
    if (!mounted) return;
    if (_clockMissedDuringScroll) {
      _clockMissedDuringScroll = false;
      _clockTick.value++;
    }
    _onFreshnessTick();
  }

  void _resumePolling() {
    if (!widget.active || !_foreground || _location == null) return;
    final now = widget.service.now();
    final locationAt = _locationAt;
    if (_candidateStops.isEmpty) {
      if (locationAt == null || now.difference(locationAt) >= _locationMaxAge) {
        unawaited(_locateAndLoad(background: true));
      }
      return;
    }
    _startClockTimer();
    _clockTick.value++;
    _onFreshnessTick(now);
  }

  void _startClockTimer() {
    if (_clockTimer != null) return;
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_shouldPoll) return;
      if (_isScrolling) {
        _clockMissedDuringScroll = true;
        return;
      }
      _clockTick.value++;
      _onFreshnessTick();
    });
  }

  void _stopTimers() {
    _clockTimer?.cancel();
    _clockTimer = null;
    _isScrolling = false;
    _clockMissedDuringScroll = false;
  }

  void _completeInFlight() {
    final inFlight = _inFlight;
    _inFlight = null;
    if (inFlight != null && !inFlight.isCompleted) {
      inFlight.complete();
    }
  }

  Future<void> _locateAndLoad({
    bool requestPermission = true,
    bool background = false,
  }) {
    if (!mounted) return Future<void>.value();

    final requestId = ++_requestId;
    _completeInFlight();
    final completer = Completer<void>();
    _inFlight = completer;

    setState(() {
      _etaRefreshing = true;
      if (!background) {
        _loading = true;
        _etaError = null;
        _etaRefreshFailed = false;
        if (_location == null) {
          _locationFailure = null;
        }
      }
    });
    _syncFetching();

    unawaited(
      _runLocateAndLoad(
        requestId,
        completer,
        requestPermission: requestPermission,
        background: background,
      ),
    );
    return completer.future;
  }

  Future<void> _runLocateAndLoad(
    int requestId,
    Completer<void> completer, {
    required bool requestPermission,
    required bool background,
  }) async {
    try {
      final result = await widget.locationService.getCurrentLocation(
        requestPermission: requestPermission,
      );
      if (!mounted || requestId != _requestId) return;

      switch (result) {
        case LocationSuccess():
          _location = result;
          _locationAt = widget.service.now();
          _locationFailure = null;
          await _fetchAndApplyStops(requestId, result);
        case LocationFailure():
          if (!background || _location == null) {
            setState(() {
              _location = null;
              _locationAt = null;
              _locationFailure = result;
              _candidateStops = const [];
              _sections = const [];
              _updatedAt = null;
              _lastAttemptAt = null;
              _etaError = null;
              _etaRefreshFailed = false;
              _partialWarning = null;
            });
            _stopTimers();
          } else {
            // Keep existing cards visible if a background re-locate failed.
            _lastAttemptAt = widget.service.now();
            setState(() {
              _etaRefreshFailed = true;
              _partialWarning = result.message ?? '未能更新目前位置，顯示上次定位附近的巴士站。';
            });
            if (_shouldPoll) {
              _startClockTimer();
            }
          }
      }
    } finally {
      if (identical(_inFlight, completer)) {
        _inFlight = null;
      }
      if (mounted && requestId == _requestId) {
        setState(() {
          _loading = false;
          _etaRefreshing = false;
        });
        _syncFetching();
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> _loadStopsForLocation(
    LocationSuccess location, {
    bool clearExisting = true,
  }) {
    if (!mounted) return Future<void>.value();

    final requestId = ++_requestId;
    _completeInFlight();
    final completer = Completer<void>();
    _inFlight = completer;

    setState(() {
      _etaRefreshing = true;
      _etaError = null;
      if (clearExisting) {
        _loading = true;
        _etaRefreshFailed = false;
        _partialWarning = null;
        _sections = const [];
        _updatedAt = null;
        _lastAttemptAt = null;
      }
    });
    _syncFetching();

    unawaited(_runFetchForLocation(requestId, completer, location));
    return completer.future;
  }

  Future<void> _refreshEtas() {
    final location = _location;
    if (location == null) return _locateAndLoad();
    final existing = _inFlight;
    if (existing != null) return existing.future;
    return _loadStopsForLocation(location, clearExisting: false);
  }

  Future<void> _runFetchForLocation(
    int requestId,
    Completer<void> completer,
    LocationSuccess location,
  ) async {
    try {
      await _fetchAndApplyStops(requestId, location);
    } finally {
      if (identical(_inFlight, completer)) {
        _inFlight = null;
      }
      if (mounted && requestId == _requestId) {
        setState(() {
          _loading = false;
          _etaRefreshing = false;
        });
        _syncFetching();
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> _fetchAndApplyStops(
    int requestId,
    LocationSuccess location,
  ) async {
    final catalog = widget.catalog.data;
    final candidates = catalog.nearbyStops(
      latitude: location.latitude,
      longitude: location.longitude,
      radiusMeters: _radiusMeters,
      limit: _maxStops,
    );

    if (candidates.isEmpty) {
      if (!mounted || requestId != _requestId) return;
      final now = widget.service.now();
      setState(() {
        _candidateStops = const [];
        _sections = const [];
        _updatedAt = now;
        _lastAttemptAt = now;
        _etaError = null;
        _etaRefreshFailed = false;
        _partialWarning = null;
      });
      _stopTimers();
      return;
    }

    final outcomes = await Future.wait(
      candidates.map((nearby) async {
        try {
          final arrivals = await widget.service.fetchStopEtas(nearby.stop.id);
          return (nearby: nearby, arrivals: arrivals, error: null as String?);
        } on BusDataException catch (error) {
          return (
            nearby: nearby,
            arrivals: const <BusArrival>[],
            error: error.message,
          );
        }
      }),
    );

    if (!mounted || requestId != _requestId) return;

    var failedCount = 0;
    String? firstError;
    final sections = <_NearbyStopSection>[];

    for (final outcome in outcomes) {
      if (outcome.error != null) {
        failedCount++;
        firstError ??= outcome.error;
        continue;
      }
      final grouped = groupStopArrivals(
        stopId: outcome.nearby.stop.id,
        arrivals: outcome.arrivals,
        catalog: catalog,
      );
      if (grouped.isNotEmpty) {
        sections.add(
          _NearbyStopSection(nearbyStop: outcome.nearby, routes: grouped),
        );
      }
    }

    if (failedCount == outcomes.length) {
      _lastAttemptAt = widget.service.now();
      setState(() {
        _candidateStops = candidates;
        _etaRefreshFailed = true;
        if (_sections.isEmpty) {
          _etaError = firstError ?? '未能取得到站時間。';
          _partialWarning = null;
        } else {
          _etaError = null;
          _partialWarning = '更新失敗，以上為上次成功取得的到站資料。${firstError ?? ''}';
        }
      });
      if (_shouldPoll) {
        _startClockTimer();
      }
      return;
    }

    final fetchedAt = widget.service.now();
    _lastAttemptAt = fetchedAt;
    final liveActivity = widget.liveActivityController;
    if (liveActivity != null &&
        liveActivity.isSupported &&
        liveActivity.activeCount > 0) {
      for (final section in sections) {
        for (final item in section.routes) {
          if (liveActivity.isTracking(item.stop)) {
            liveActivity.recordArrivals(item.stop, item.arrivals, fetchedAt);
          }
        }
      }
    }
    setState(() {
      _candidateStops = candidates;
      _sections = sections;
      _updatedAt = fetchedAt;
      _loading = false;
      _etaRefreshing = false;
      _etaError = null;
      _etaRefreshFailed = false;
      _partialWarning = failedCount > 0
          ? '部分附近巴士站未能載入到站時間（$failedCount/${outcomes.length}）。'
          : null;
    });
    _syncFetching();

    if (_shouldPoll) {
      _startClockTimer();
    }
  }

  void _selectRadius(double radius) {
    if (_radiusMeters == radius) return;
    AppHaptics.tabSwitch();
    setState(() => _radiusMeters = radius);
    final location = _location;
    if (location != null) {
      unawaited(_loadStopsForLocation(location));
    } else {
      unawaited(_locateAndLoad());
    }
  }

  Future<void> _togglePinStop(
    BuildContext context,
    BusRoute route,
    RouteStop stop,
    BusStop stopInfo,
  ) async {
    final wasPinned = widget.homeStore.isStopPinned(stop);
    if (wasPinned) {
      AppHaptics.unpin();
    } else {
      AppHaptics.pin();
    }
    final pinned = await widget.homeStore.toggleStop(stop);
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? '已置頂 ${route.number}（${stopInfo.displayName}）到「我的」'
              : '已取消置頂 ${route.number}（${stopInfo.displayName}）',
        ),
      ),
    );
  }

  Widget _buildControlsStrip(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final radius in _radiusOptions) ...[
                    ChoiceChip(
                      label: Text('${radius.round()} 米'),
                      selected: _radiusMeters == radius,
                      onSelected: (_) => _selectRadius(radius),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
          TextButton.icon(
            onPressed: (_loading || _etaRefreshing)
                ? null
                : () {
                    AppHaptics.refresh();
                    unawaited(_locateAndLoad());
                  },
            icon: const Icon(Icons.my_location, size: 18),
            label: const Text('重新定位'),
            style: TextButton.styleFrom(
              foregroundColor: tokens.kmbAccent,
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required List<Widget> actions,
  }) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Center(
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
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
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
                  child: Icon(icon, size: 32, color: tokens.kmbAccent),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFailureBody(BuildContext context, LocationFailure failure) {
    switch (failure.kind) {
      case LocationFailureKind.serviceDisabled:
        return _buildStatusCard(
          context,
          icon: Icons.location_off_outlined,
          title: '未開啟定位服務',
          description: '請開啟裝置的定位服務，以自動尋找附近的巴士站及實時到站時間。',
          actions: [
            FilledButton.icon(
              onPressed: () =>
                  unawaited(widget.locationService.openLocationSettings()),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('開啟定位設定'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                AppHaptics.refresh();
                unawaited(_locateAndLoad());
              },
              icon: const Icon(Icons.refresh),
              label: const Text('重試'),
            ),
          ],
        );
      case LocationFailureKind.permissionDenied:
        return _buildStatusCard(
          context,
          icon: Icons.near_me_outlined,
          title: '需要定位權限',
          description: '允許使用「使用 App 期間」位置權限，即可查看您附近的巴士站並快速置頂路線。',
          actions: [
            FilledButton.icon(
              onPressed: () {
                AppHaptics.refresh();
                unawaited(_locateAndLoad());
              },
              icon: const Icon(Icons.my_location),
              label: const Text('允許定位'),
            ),
          ],
        );
      case LocationFailureKind.permissionDeniedForever:
        return _buildStatusCard(
          context,
          icon: Icons.location_disabled_outlined,
          title: '定位權限已被停用',
          description: '請前往系統設定為「Plan 0」開啟位置權限，然後返回查看附近站點。',
          actions: [
            FilledButton.icon(
              onPressed: () =>
                  unawaited(widget.locationService.openAppSettings()),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('前往設定'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                AppHaptics.refresh();
                unawaited(_locateAndLoad(requestPermission: false));
              },
              icon: const Icon(Icons.refresh),
              label: const Text('重新檢查'),
            ),
          ],
        );
      case LocationFailureKind.unavailable:
        return DataError(
          message: failure.message ?? '無法取得目前位置，請稍後重試。',
          onRetry: () {
            AppHaptics.refresh();
            unawaited(_locateAndLoad());
          },
        );
    }
  }

  Widget _buildStopHeader(BuildContext context, NearbyStop nearbyStop) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final stop = nearbyStop.stop;
    final stopCode = stop.stopCode;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  stop.displayName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (stopCode != null) StopCodeBadge(code: stopCode),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: tokens.subtleSurface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: tokens.cardBorder),
            ),
            child: Text(
              formatDistanceMeters(nearbyStop.distanceMeters),
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textSecondary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteCard(
    BuildContext context,
    BusStop stopInfo,
    NearbyStopRoute item,
  ) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isLongWin = item.arrivals.any((arrival) => arrival.company == 'LWB');
    final operatorAccent = isLongWin ? tokens.lwbAccent : tokens.kmbAccent;
    final hasSecondary = hasSecondaryArrivalText(item.arrivals);

    return Padding(
      key: ValueKey(item.stop.key),
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: tokens.cardSurface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: tokens.cardBorder),
        ),
        child: InkWell(
          onTap: () => widget.onOpenRoute(item.route, item.stop),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 5,
                child: Container(color: operatorAccent),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(19, 12, 10, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final liveActivity = widget.liveActivityController;
                    final showLiveActivity =
                        liveActivity != null && _liveActivitySupported;
                    final maxEtaWidth = constraints.hasBoundedWidth
                        ? constraints.maxWidth *
                              (showLiveActivity ? 0.36 : 0.42)
                        : double.infinity;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  RouteBadge(
                                    number: item.route.number,
                                    accent: operatorAccent,
                                    compact: true,
                                  ),
                                  Text(
                                    '往 ${item.route.destination}',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: tokens.textPrimary,
                                          fontWeight: FontWeight.bold,
                                        ),
                                  ),
                                  if (item.route.serviceType != 1)
                                    MetaChip(label: item.route.serviceLabel),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: maxEtaWidth,
                              ),
                              child: EtaFreshnessPill(
                                identityKey: item.stop.key,
                                arrivals: item.arrivals,
                                updatedAt: _updatedAt,
                                lastAttemptAt: _lastAttemptAt,
                                now: widget.service.now,
                                error: _etaError,
                                hasError: _etaRefreshFailed,
                                loading: _etaRefreshing,
                                clockListenable: _clockTick,
                                primaryFontSize: 18,
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (showLiveActivity) ...[
                              LiveActivityToggleButton(
                                controller: liveActivity,
                                route: item.route,
                                stop: item.stop,
                                stopDisplayName: stopInfo.displayName,
                                stopCode: stopInfo.stopCode,
                                arrivals: item.arrivals,
                                updatedAt: _updatedAt,
                                accent: operatorAccent,
                                size: 34,
                              ),
                              const SizedBox(width: 2),
                            ],
                            ListenableBuilder(
                              listenable: widget.homeStore,
                              builder: (context, _) {
                                final loaded = widget.homeStore.loaded;
                                final pinned =
                                    loaded &&
                                    widget.homeStore.isStopPinned(item.stop);
                                return IconButton(
                                  tooltip: pinned ? '取消置頂站點' : '置頂站點到「我的」',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  icon: Icon(
                                    pinned
                                        ? Icons.push_pin
                                        : Icons.push_pin_outlined,
                                    size: 20,
                                    color: !loaded
                                        ? null
                                        : (pinned
                                              ? tokens.kmbAccent
                                              : tokens.textSecondary),
                                  ),
                                  onPressed: loaded
                                      ? () => unawaited(
                                          _togglePinStop(
                                            context,
                                            item.route,
                                            item.stop,
                                            stopInfo,
                                          ),
                                        )
                                      : null,
                                );
                              },
                            ),
                          ],
                        ),
                        if (hasSecondary) ...[
                          const SizedBox(height: 6),
                          SecondaryArrivalLine(
                            identityKey: item.stop.key,
                            arrivals: item.arrivals,
                            updatedAt: _updatedAt,
                            now: widget.service.now,
                            clockListenable: _clockTick,
                            textAlign: TextAlign.start,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyOrErrorScrollView(
    BuildContext context,
    List<String> warnings,
    Widget content,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildControlsStrip(context),
                if (warnings.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final warning in warnings)
                          DataNotice(message: warning),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
                  child: content,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final warnings = <String>[
      if (widget.catalog.warning case final String warning) warning,
      if (_partialWarning case final String warning) warning,
    ];

    Widget body;
    if (!_hasActivated ||
        (_loading && _location == null && _locationFailure == null) ||
        (_loading &&
            _location != null &&
            _sections.isEmpty &&
            _etaError == null)) {
      body = _buildEmptyOrErrorScrollView(
        context,
        warnings,
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                '正在取得位置及附近巴士站…',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (_locationFailure case final LocationFailure failure) {
      body = _buildEmptyOrErrorScrollView(
        context,
        warnings,
        _buildFailureBody(context, failure),
      );
    } else if (_etaError case final String error when _sections.isEmpty) {
      body = _buildEmptyOrErrorScrollView(
        context,
        warnings,
        DataError(
          message: '未能載入附近巴士到站時間。\n$error',
          onRetry: () {
            AppHaptics.refresh();
            unawaited(_refreshEtas());
          },
        ),
      );
    } else if (_candidateStops.isEmpty) {
      final canExpand = _radiusMeters < _radiusOptions.last;
      final nextRadius = _radiusOptions.firstWhere(
        (r) => r > _radiusMeters,
        orElse: () => _radiusOptions.last,
      );
      body = _buildEmptyOrErrorScrollView(
        context,
        warnings,
        _buildStatusCard(
          context,
          icon: Icons.directions_bus_outlined,
          title: '附近 ${_radiusMeters.round()} 米內未找到巴士站',
          description: '您可以擴大搜尋範圍或重新定位，查看附近的九巴及龍運路線。',
          actions: [
            if (canExpand)
              FilledButton.icon(
                onPressed: () => _selectRadius(nextRadius),
                icon: const Icon(Icons.radar),
                label: Text('擴大至 ${nextRadius.round()} 米'),
              ),
            OutlinedButton.icon(
              onPressed: () {
                AppHaptics.refresh();
                unawaited(_locateAndLoad());
              },
              icon: const Icon(Icons.my_location),
              label: const Text('重新定位'),
            ),
          ],
        ),
      );
    } else if (_sections.isEmpty) {
      final canExpand = _radiusMeters < _radiusOptions.last;
      final nextRadius = _radiusOptions.firstWhere(
        (r) => r > _radiusMeters,
        orElse: () => _radiusOptions.last,
      );
      body = _buildEmptyOrErrorScrollView(
        context,
        warnings,
        _buildStatusCard(
          context,
          icon: Icons.schedule_outlined,
          title: '附近巴士站暫時未有班次資料',
          description: '已找到 ${_candidateStops.length} 個附近巴士站，但現時沒有即將開出的班次。',
          actions: [
            if (canExpand)
              FilledButton.icon(
                onPressed: () => _selectRadius(nextRadius),
                icon: const Icon(Icons.radar),
                label: Text('擴大至 ${nextRadius.round()} 米'),
              ),
            OutlinedButton.icon(
              onPressed: () {
                AppHaptics.refresh();
                unawaited(_refreshEtas());
              },
              icon: const Icon(Icons.refresh),
              label: const Text('重新載入'),
            ),
          ],
        ),
      );
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            if (notification is ScrollStartNotification) {
              _isScrolling = true;
            } else if (notification is ScrollEndNotification) {
              _onScrollEnd();
            }
          }
          return false;
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildControlsStrip(context)),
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
            for (final section in _sections) ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: _buildStopHeader(context, section.nearbyStop),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: section.routes.length,
                  itemBuilder: (context, index) => _buildRouteCard(
                    context,
                    section.nearbyStop.stop,
                    section.routes[index],
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () {
        AppHaptics.refresh();
        return _locateAndLoad(background: _location != null);
      },
      child: body,
    );
  }
}
