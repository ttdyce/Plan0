import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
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
import '../widgets/eta_sound_wave_bar.dart';
import '../widgets/stop_eta_placeholder.dart';
import '../widgets/stop_list_scroll.dart';
import 'route_stops_map_screen.dart';

/// Displays all stops along a [BusRoute] with live ETAs and pin controls.
class RouteDetailsScreen extends StatefulWidget {
  const RouteDetailsScreen({
    super.key,
    required this.route,
    required this.catalog,
    required this.service,
    required this.homeStore,
    this.initialStop,
    this.locationService,
    this.liveActivityController,
    this.tabActiveListenable,
  });

  final BusRoute route;
  final CachedData<Catalog> catalog;
  final BusService service;
  final HomeStore homeStore;
  final RouteStop? initialStop;
  final LocationService? locationService;
  final LiveActivityController? liveActivityController;
  final ValueListenable<bool>? tabActiveListenable;

  @override
  State<RouteDetailsScreen> createState() => _RouteDetailsScreenState();
}

class _PendingRouteEta {
  const _PendingRouteEta.success({
    required Map<int, List<BusArrival>> this.arrivalsBySeq,
    required DateTime this.updatedAt,
  }) : error = null;

  const _PendingRouteEta.failure(String this.error)
    : arrivalsBySeq = null,
      updatedAt = null;

  final Map<int, List<BusArrival>>? arrivalsBySeq;
  final DateTime? updatedAt;
  final String? error;
}

class _RouteDetailsScreenState extends State<RouteDetailsScreen>
    with WidgetsBindingObserver {
  late BusRoute _activeRoute;
  RouteStop? _activeInitialStop;
  late Future<CachedData<List<RouteStop>>> _stops;
  List<RouteStop>? _loadedStops;
  Map<int, List<BusArrival>>? _arrivalsBySeq;
  DateTime? _updatedAt;
  DateTime? _lastAttemptAt;
  String? _etaError;
  bool _etaLoading = false;
  bool _foreground = true;
  bool _tabActive = true;
  bool _mapOpen = false;
  bool _isScrolling = false;
  bool _clockMissedDuringScroll = false;
  int _etaRequestId = 0;
  Completer<void>? _inFlight;
  bool _inFlightManual = false;
  Timer? _clockTimer;
  _PendingRouteEta? _pendingEtaResult;
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  late LocationService _locationService;
  LocationSuccess? _userLocation;
  int _locationRequestId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _tabActive = widget.tabActiveListenable?.value ?? true;
    widget.tabActiveListenable?.addListener(_onTabActiveChanged);
    _locationService = widget.locationService ?? const LocationService();
    _activeRoute = widget.route;
    _activeInitialStop = widget.initialStop;
    _stops = _loadStopsFuture(_activeRoute);
    _syncEtaPolling(initializing: true);
    unawaited(_loadLocationOnce());
  }

  Future<CachedData<List<RouteStop>>> _loadStopsFuture(
    BusRoute route, {
    bool forceRefresh = false,
  }) {
    late final Future<CachedData<List<RouteStop>>> future;
    future = widget.service
        .loadRouteStops(route, forceRefresh: forceRefresh)
        .then((cached) {
          if (mounted && identical(_stops, future)) {
            _loadedStops = cached.data;
            _reportLiveActivityArrivals(_arrivalsBySeq, _updatedAt);
          }
          return cached;
        });
    return future;
  }

  void _reportLiveActivityArrivals(
    Map<int, List<BusArrival>>? arrivalsBySeq,
    DateTime? updatedAt,
  ) {
    final liveActivity = widget.liveActivityController;
    final stops = _loadedStops;
    if (liveActivity == null ||
        !liveActivity.isSupported ||
        liveActivity.activeCount == 0 ||
        arrivalsBySeq == null ||
        updatedAt == null ||
        stops == null) {
      return;
    }
    for (final stop in stops) {
      if (liveActivity.isTracking(stop)) {
        liveActivity.recordArrivals(
          stop,
          arrivalsBySeq[stop.sequence] ?? const <BusArrival>[],
          updatedAt,
        );
      }
    }
  }

  void _switchRoute(BusRoute route, {required RouteStop? initialStop}) {
    _activeRoute = route;
    _activeInitialStop = initialStop;
    _loadedStops = null;
    _stops = _loadStopsFuture(route);
    _stopEtaTimers();
    _etaRequestId++;
    _completeInFlight();
    _arrivalsBySeq = null;
    _updatedAt = null;
    _lastAttemptAt = null;
    _etaError = null;
    _pendingEtaResult = null;
    _etaLoading = false;
    _inFlightManual = false;
    _isScrolling = false;
    _clockMissedDuringScroll = false;
    _syncEtaPolling(initializing: true);
  }

  void _reverseRoute(BusRoute opposite) {
    AppHaptics.tabSwitch();
    setState(() => _switchRoute(opposite, initialStop: null));
  }

  @override
  void didUpdateWidget(RouteDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabActiveListenable != widget.tabActiveListenable) {
      oldWidget.tabActiveListenable?.removeListener(_onTabActiveChanged);
      widget.tabActiveListenable?.addListener(_onTabActiveChanged);
      final nextActive = widget.tabActiveListenable?.value ?? true;
      if (_tabActive != nextActive) {
        _tabActive = nextActive;
        _syncEtaPolling();
        if (_shouldPoll && mounted) {
          _clockTick.value++;
        }
      }
    }
    if (oldWidget.locationService != widget.locationService) {
      _locationService = widget.locationService ?? const LocationService();
    }
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.service != widget.service) {
      _switchRoute(widget.route, initialStop: widget.initialStop);
    } else if (oldWidget.initialStop?.key != widget.initialStop?.key &&
        _activeRoute.key == widget.route.key) {
      _activeInitialStop = widget.initialStop;
    }
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.locationService != widget.locationService) {
      _userLocation = null;
      unawaited(_loadLocationOnce());
    }
  }

  Future<void> _loadLocationOnce() async {
    final requestId = ++_locationRequestId;
    final result = await _locationService.getCurrentLocation();
    if (!mounted || requestId != _locationRequestId) return;
    if (result is LocationSuccess) {
      setState(() => _userLocation = result);
    }
  }

  bool get _shouldPoll => _foreground && !_mapOpen && _tabActive;

  void _onTabActiveChanged() {
    final active = widget.tabActiveListenable?.value ?? true;
    if (_tabActive == active) return;
    _tabActive = active;
    _syncEtaPolling();
    if (_shouldPoll && mounted) {
      _clockTick.value++;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _syncEtaPolling();
    if (_shouldPoll && mounted) {
      _clockTick.value++;
    }
  }

  EtaFreshnessState _evaluateFreshness() {
    return EtaFreshnessState.evaluate(
      now: widget.service.now(),
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      loading: _etaLoading,
      hasError: _etaError != null,
    );
  }

  void _onFreshnessTick({bool initializing = false}) {
    if (!mounted || !_shouldPoll || _isScrolling) return;
    if (_evaluateFreshness().shouldAutoRefetch) {
      unawaited(_refreshEtas(initializing: initializing));
    }
  }

  void _syncEtaPolling({bool initializing = false}) {
    if (!_shouldPoll) {
      _stopEtaTimers();
      return;
    }
    if (_clockTimer == null) {
      _startClockTimer();
    }
    _onFreshnessTick(initializing: initializing);
  }

  void _startClockTimer() {
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_shouldPoll) return;
      if (_isScrolling) {
        _clockMissedDuringScroll = true;
      } else {
        _clockTick.value++;
        _onFreshnessTick();
      }
    });
  }

  void _stopEtaTimers() {
    _clockTimer?.cancel();
    _clockTimer = null;
  }

  void _completeInFlight() {
    final inFlight = _inFlight;
    _inFlight = null;
    _inFlightManual = false;
    if (inFlight != null && !inFlight.isCompleted) {
      inFlight.complete();
    }
  }

  void _applyPendingResult(_PendingRouteEta result) {
    if (result.error case final String error) {
      _etaError = error;
    } else {
      _arrivalsBySeq = result.arrivalsBySeq;
      _updatedAt = result.updatedAt;
      _etaError = null;
    }
  }

  Future<void> _refreshEtas({bool manual = false, bool initializing = false}) {
    if (!mounted || !_shouldPoll) return Future<void>.value();
    final existing = _inFlight;
    if (existing != null) {
      if (manual) {
        _inFlightManual = true;
      }
      return existing.future;
    }

    final requestId = ++_etaRequestId;
    final completer = Completer<void>();
    _inFlight = completer;
    _inFlightManual = manual;
    if (initializing) {
      _etaLoading = true;
    } else {
      setState(() => _etaLoading = true);
    }
    unawaited(_runRefreshEtas(requestId, completer));
    return completer.future;
  }

  Future<void> _runRefreshEtas(int requestId, Completer<void> completer) async {
    _PendingRouteEta? result;
    try {
      final arrivalsBySeq = await widget.service.fetchRouteEtas(_activeRoute);
      if (!mounted || requestId != _etaRequestId) return;
      final fetchedAt = widget.service.now();
      _lastAttemptAt = fetchedAt;
      _reportLiveActivityArrivals(arrivalsBySeq, fetchedAt);
      result = _PendingRouteEta.success(
        arrivalsBySeq: arrivalsBySeq,
        updatedAt: fetchedAt,
      );
    } on BusDataException catch (error) {
      if (!mounted || requestId != _etaRequestId) return;
      _lastAttemptAt = widget.service.now();
      result = _PendingRouteEta.failure(error.message);
    } finally {
      final isCurrent = mounted && requestId == _etaRequestId;
      final isManual = isCurrent && _inFlightManual;
      if (identical(_inFlight, completer)) {
        _inFlight = null;
        _inFlightManual = false;
      }
      if (isCurrent) {
        if (result != null && !isManual && _isScrolling) {
          _pendingEtaResult = result;
          _etaLoading = false;
        } else {
          _pendingEtaResult = null;
          setState(() {
            _etaLoading = false;
            if (result != null) {
              _applyPendingResult(result);
            }
          });
        }
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  void _onScrollingChanged(bool scrolling) {
    if (_isScrolling == scrolling) return;
    _isScrolling = scrolling;
    if (!scrolling && mounted) {
      final pending = _pendingEtaResult;
      if (pending != null) {
        _pendingEtaResult = null;
        _clockMissedDuringScroll = false;
        setState(() {
          _applyPendingResult(pending);
        });
      } else if (_clockMissedDuringScroll) {
        _clockMissedDuringScroll = false;
        _clockTick.value++;
      }
      _onFreshnessTick();
    }
  }

  @override
  void dispose() {
    widget.tabActiveListenable?.removeListener(_onTabActiveChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopEtaTimers();
    _etaRequestId++;
    _locationRequestId++;
    _completeInFlight();
    _clockTick.dispose();
    super.dispose();
  }

  void _reload() {
    AppHaptics.refresh();
    _isScrolling = false;
    _clockMissedDuringScroll = false;
    _pendingEtaResult = null;
    setState(() {
      _stops = _loadStopsFuture(_activeRoute, forceRefresh: true);
    });
    if (_shouldPoll) {
      unawaited(_refreshEtas(manual: true));
    }
  }

  Future<void> _openStopMap(RouteStop stop, List<RouteStop> stops) async {
    final stopsById = widget.catalog.data.stopsById;
    final hasAnyCoordinate = stops.any(
      (s) => stopsById[s.stopId]?.hasLocation ?? false,
    );
    if (!hasAnyCoordinate) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(content: Text('目前離線快取未包含巴士站地圖座標，請連線後重新整理。')),
      );
      return;
    }

    AppHaptics.keyTap();
    _mapOpen = true;
    _syncEtaPolling();
    RouteStopsMapResult? latestResult;
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          builder: (context) => RouteStopsMapScreen(
            route: _activeRoute,
            catalog: widget.catalog,
            stops: stops,
            initialStop: stop,
            service: widget.service,
            homeStore: widget.homeStore,
            locationService: _locationService,
            liveActivityController: widget.liveActivityController,
            initialArrivalsBySeq: _arrivalsBySeq,
            initialUpdatedAt: _updatedAt,
            initialLastAttemptAt: _lastAttemptAt,
            initialEtaError: _etaError,
            onEtaSnapshot: (snapshot) => latestResult = snapshot,
          ),
        ),
      );
    } finally {
      if (mounted) {
        _mapOpen = false;
        final result = latestResult;
        if (result != null) {
          final mapAttempt = result.lastAttemptAt;
          final currentAttempt = _lastAttemptAt;
          final isFresher =
              mapAttempt != null &&
              (currentAttempt == null || !mapAttempt.isBefore(currentAttempt));
          if (isFresher) {
            _etaRequestId++;
            _completeInFlight();
            setState(() {
              _etaLoading = false;
              _pendingEtaResult = null;
              _arrivalsBySeq = result.arrivalsBySeq;
              _updatedAt = result.updatedAt;
              _lastAttemptAt = result.lastAttemptAt;
              _etaError = result.etaError;
            });
            _reportLiveActivityArrivals(_arrivalsBySeq, _updatedAt);
          }
        }
        _syncEtaPolling();
        _clockTick.value++;
      }
    }
  }

  Future<void> _togglePinRoute() async {
    final wasPinned = widget.homeStore.isRoutePinned(_activeRoute);
    if (wasPinned) {
      AppHaptics.unpin();
    } else {
      AppHaptics.pin();
    }
    final pinned = await widget.homeStore.toggleRoute(_activeRoute);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? '已置頂路線 ${_activeRoute.number} 到主頁'
              : '已取消置頂路線 ${_activeRoute.number}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CachedData<List<RouteStop>>>(
      future: _stops,
      builder: (context, snapshot) {
        final Widget body;
        if (snapshot.connectionState != ConnectionState.done) {
          body = const Center(child: CircularProgressIndicator());
        } else if (snapshot.hasError) {
          body = DataError(
            message: '未能載入站點資料。\n${snapshot.error}',
            onRetry: _reload,
          );
        } else {
          final result = snapshot.requireData;
          body = _RouteStopsList(
            key: ObjectKey(_stops),
            route: _activeRoute,
            catalog: widget.catalog,
            result: result,
            service: widget.service,
            homeStore: widget.homeStore,
            liveActivityController: widget.liveActivityController,
            initialStop: _activeInitialStop,
            userLocation: _userLocation,
            arrivalsBySeq: _arrivalsBySeq,
            updatedAt: _updatedAt,
            lastAttemptAt: _lastAttemptAt,
            etaError: _etaError,
            etaLoading: _etaLoading,
            clockListenable: _clockTick,
            onRefreshEtas: () => _refreshEtas(manual: true),
            onRetryEtas: () => unawaited(_refreshEtas(manual: true)),
            onScrollingChanged: _onScrollingChanged,
            onOpenStopMap: (stop) => unawaited(_openStopMap(stop, result.data)),
          );
        }
        final oppositeRoute = widget.catalog.data.oppositeRoute(_activeRoute);
        return Scaffold(
          appBar: AppBar(
            title: Text(
              '${_activeRoute.number} 往 ${_activeRoute.destination}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (oppositeRoute != null)
                IconButton(
                  tooltip: '相反方向（往 ${oppositeRoute.destination}）',
                  onPressed: () => _reverseRoute(oppositeRoute),
                  icon: const Icon(Icons.swap_horiz),
                ),
              ListenableBuilder(
                listenable: widget.homeStore,
                builder: (context, _) {
                  final tokens = BusTrackerTheme.of(context);
                  final loaded = widget.homeStore.loaded;
                  final pinned =
                      loaded && widget.homeStore.isRoutePinned(_activeRoute);
                  return IconButton(
                    tooltip: pinned ? '取消置頂路線' : '置頂路線',
                    onPressed: loaded
                        ? () => unawaited(_togglePinRoute())
                        : null,
                    icon: Icon(
                      pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      color: loaded && pinned ? tokens.kmbAccent : null,
                    ),
                  );
                },
              ),
            ],
          ),
          body: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: body,
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: EtaSoundWaveBar(active: _etaLoading),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// Three-phase initial scroll keeps ETA cards unmounted until the target stop's
// offset is measured from non-network placeholders and jumped to without triggering
// offscreen ETA requests.
enum _InitialScrollPhase { ready, measuring, jumping }

class _RouteStopsList extends StatefulWidget {
  const _RouteStopsList({
    super.key,
    required this.route,
    required this.catalog,
    required this.result,
    required this.service,
    required this.homeStore,
    this.liveActivityController,
    required this.initialStop,
    required this.userLocation,
    required this.arrivalsBySeq,
    required this.updatedAt,
    required this.lastAttemptAt,
    required this.etaError,
    required this.etaLoading,
    required this.clockListenable,
    required this.onRefreshEtas,
    required this.onRetryEtas,
    required this.onScrollingChanged,
    required this.onOpenStopMap,
  });

  final BusRoute route;
  final CachedData<Catalog> catalog;
  final CachedData<List<RouteStop>> result;
  final BusService service;
  final HomeStore homeStore;
  final LiveActivityController? liveActivityController;
  final RouteStop? initialStop;
  final LocationSuccess? userLocation;
  final Map<int, List<BusArrival>>? arrivalsBySeq;
  final DateTime? updatedAt;
  final DateTime? lastAttemptAt;
  final String? etaError;
  final bool etaLoading;
  final Listenable clockListenable;
  final Future<void> Function() onRefreshEtas;
  final VoidCallback onRetryEtas;
  final ValueChanged<bool> onScrollingChanged;
  final ValueChanged<RouteStop> onOpenStopMap;

  @override
  State<_RouteStopsList> createState() => _RouteStopsListState();
}

class _RouteStopsListState extends State<_RouteStopsList> {
  static const _listPadding = 16.0;
  static const _maxJumpAdjustments = 2;

  final _targetKey = GlobalKey();
  final _prev1Key = GlobalKey();
  final _prev2Key = GlobalKey();
  final _closestMeasureTargetKey = GlobalKey();
  final _closestMeasurePrev1Key = GlobalKey();
  final _closestMeasurePrev2Key = GlobalKey();
  final _liveClosestKey = GlobalKey();
  final _liveClosestPrev1Key = GlobalKey();
  final _liveClosestPrev2Key = GlobalKey();
  ScrollController? _measureController;
  ScrollController? _closestMeasureController;
  ScrollController? _scrollController;
  late _InitialScrollPhase _phase;
  late List<({String raw, String name, String? code})> _parsedStops;
  int _targetStopIndex = -1;
  int _initialScrollIndex = -1;
  ({int index, double distanceMeters})? _closestStop;
  String? _closestDistanceLabel;
  double? _pendingScrollOffset;
  int _jumpAdjustments = 0;
  bool _userHasScrolled = false;
  bool _hasAutoScrolledToClosest = false;
  bool _measuringClosestStop = false;
  bool _liveActivitySupported = false;

  @override
  void initState() {
    super.initState();
    _liveActivitySupported =
        widget.liveActivityController?.isSupported ?? false;
    widget.liveActivityController?.addListener(_onLiveActivityChanged);
    _parsedStops = _buildParsedStops();
    _targetStopIndex = _findTargetStopIndex(
      widget.result.data,
      widget.initialStop,
    );
    _updateClosestStop();
    _initialScrollIndex = _targetStopIndex >= 0
        ? _targetStopIndex
        : (_closestStop?.index ?? -1);
    if (_targetStopIndex < 0 && _closestStop != null) {
      _hasAutoScrolledToClosest = true;
    }
    if (_initialScrollIndex < 0) {
      _phase = _InitialScrollPhase.ready;
      _scrollController = ScrollController();
    } else {
      _phase = _InitialScrollPhase.measuring;
      _measureController = ScrollController();
      WidgetsBinding.instance.addPostFrameCallback(_measureAndJump);
    }
  }

  void _onLiveActivityChanged() {
    final supported = widget.liveActivityController?.isSupported ?? false;
    if (supported != _liveActivitySupported && mounted) {
      setState(() => _liveActivitySupported = supported);
    }
  }

  @override
  void didUpdateWidget(_RouteStopsList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveActivityController != widget.liveActivityController) {
      oldWidget.liveActivityController?.removeListener(_onLiveActivityChanged);
      _liveActivitySupported =
          widget.liveActivityController?.isSupported ?? false;
      widget.liveActivityController?.addListener(_onLiveActivityChanged);
    }
    final stopsChanged = oldWidget.result.data != widget.result.data;
    final catalogChanged = oldWidget.catalog.data != widget.catalog.data;
    final locationChanged = oldWidget.userLocation != widget.userLocation;
    final initialStopChanged =
        oldWidget.initialStop?.key != widget.initialStop?.key;
    if (stopsChanged || catalogChanged) {
      _parsedStops = _buildParsedStops();
    }
    if (stopsChanged || initialStopChanged) {
      _targetStopIndex = _findTargetStopIndex(
        widget.result.data,
        widget.initialStop,
      );
    }
    if (stopsChanged || catalogChanged || locationChanged) {
      _updateClosestStop();
    }
    if (_targetStopIndex < 0 &&
        !_hasAutoScrolledToClosest &&
        !_userHasScrolled &&
        _closestStop != null &&
        _phase == _InitialScrollPhase.ready) {
      _beginClosestStopScroll();
    }
  }

  void _updateClosestStop() {
    final location = widget.userLocation;
    if (location == null) {
      _closestStop = null;
      _closestDistanceLabel = null;
      return;
    }
    final closest = findClosestRouteStop(
      stops: widget.result.data,
      stopsById: widget.catalog.data.stopsById,
      latitude: location.latitude,
      longitude: location.longitude,
    );
    _closestStop = closest;
    _closestDistanceLabel = closest == null
        ? null
        : formatDistanceMeters(closest.distanceMeters);
  }

  List<({String raw, String name, String? code})> _buildParsedStops() {
    final stopsById = widget.catalog.data.stopsById;
    return widget.result.data
        .map((stop) {
          final raw = stopsById[stop.stopId]?.name ?? '站名未提供（${stop.stopId}）';
          final (:name, :code) = BusStop.splitStopName(raw);
          return (raw: raw, name: name, code: code);
        })
        .toList(growable: false);
  }

  @override
  void dispose() {
    widget.liveActivityController?.removeListener(_onLiveActivityChanged);
    _measureController?.dispose();
    _closestMeasureController?.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  static int _findTargetStopIndex(List<RouteStop> stops, RouteStop? target) {
    if (target == null || stops.isEmpty) return -1;
    final exact = stops.indexWhere((stop) => stop.key == target.key);
    if (exact >= 0) return exact;
    return stops.indexWhere((stop) => stop.stopId == target.stopId);
  }

  void _measureAndJump(Duration _) {
    if (!mounted || _phase != _InitialScrollPhase.measuring) return;
    final measureController = _measureController;
    _measureController = null;
    final targetRaw = revealOffsetForKey(_targetKey);
    if (targetRaw == null) {
      measureController?.dispose();
      _scrollController = ScrollController();
      setState(() => _phase = _InitialScrollPhase.ready);
      return;
    }

    final position = measureController != null && measureController.hasClients
        ? measureController.position
        : null;
    final maxExtent = position?.maxScrollExtent ?? double.infinity;
    final viewportDimension = position?.viewportDimension ?? 0.0;

    final prev2Raw = _initialScrollIndex >= 2
        ? revealOffsetForKey(_prev2Key)
        : null;
    final prev1Raw = _initialScrollIndex >= 1
        ? revealOffsetForKey(_prev1Key)
        : null;
    final targetOffset = computeStopListRevealOffset(
      targetRaw: targetRaw,
      prev1Raw: prev1Raw,
      prev2Raw: prev2Raw,
      viewportDimension: viewportDimension,
      maxScrollExtent: maxExtent,
      listPadding: _listPadding,
    );
    measureController?.dispose();

    if (targetOffset <= 0.0) {
      _scrollController = ScrollController();
      setState(() => _phase = _InitialScrollPhase.ready);
      return;
    }

    _pendingScrollOffset = targetOffset;
    _scrollController = ScrollController(initialScrollOffset: targetOffset);
    setState(() => _phase = _InitialScrollPhase.jumping);
    WidgetsBinding.instance.addPostFrameCallback(_finishJump);
  }

  void _beginClosestStopScroll() {
    _hasAutoScrolledToClosest = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _userHasScrolled ||
          _closestStop == null ||
          _scrollController == null) {
        return;
      }
      if (revealOffsetForKey(_liveClosestKey) != null) {
        unawaited(
          scrollStopListToTarget(
            controller: _scrollController!,
            measuredOffset: null,
            liveTargetKey: _liveClosestKey,
            livePrev1Key: _liveClosestPrev1Key,
            livePrev2Key: _liveClosestPrev2Key,
            targetIndex: _closestStop!.index,
            listPadding: _listPadding,
            isCancelled: () => !mounted || _userHasScrolled,
            animate: true,
          ),
        );
        return;
      }
      setState(() {
        _closestMeasureController?.dispose();
        _closestMeasureController = ScrollController();
        _measuringClosestStop = true;
      });
      WidgetsBinding.instance.addPostFrameCallback(_measureAndScrollToClosest);
    });
  }

  void _measureAndScrollToClosest(Duration _) {
    if (!mounted || !_measuringClosestStop) return;
    final closest = _closestStop;
    final measureController = _closestMeasureController;
    _closestMeasureController = null;
    final targetRaw = revealOffsetForKey(_closestMeasureTargetKey);
    final prev1Raw = closest != null && closest.index >= 1
        ? revealOffsetForKey(_closestMeasurePrev1Key)
        : null;
    final prev2Raw = closest != null && closest.index >= 2
        ? revealOffsetForKey(_closestMeasurePrev2Key)
        : null;
    final position = measureController != null && measureController.hasClients
        ? measureController.position
        : null;
    final viewportDimension = position?.viewportDimension ?? 0.0;
    final maxScrollExtent = position?.maxScrollExtent ?? double.infinity;
    measureController?.dispose();
    setState(() => _measuringClosestStop = false);

    if (_userHasScrolled ||
        targetRaw == null ||
        closest == null ||
        _scrollController == null) {
      return;
    }

    final measuredOffset = computeStopListRevealOffset(
      targetRaw: targetRaw,
      prev1Raw: prev1Raw,
      prev2Raw: prev2Raw,
      viewportDimension: viewportDimension,
      maxScrollExtent: maxScrollExtent,
      listPadding: _listPadding,
    );
    unawaited(
      scrollStopListToTarget(
        controller: _scrollController!,
        measuredOffset: measuredOffset,
        liveTargetKey: _liveClosestKey,
        livePrev1Key: _liveClosestPrev1Key,
        livePrev2Key: _liveClosestPrev2Key,
        targetIndex: closest.index,
        listPadding: _listPadding,
        isCancelled: () => !mounted || _userHasScrolled,
        animate: true,
      ),
    );
  }

  void _finishJump(Duration _) {
    if (!mounted || _phase != _InitialScrollPhase.jumping) return;
    final controller = _scrollController;
    final target = _pendingScrollOffset;
    if (controller != null && controller.hasClients && target != null) {
      final position = controller.position;
      final clamped = target
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - clamped).abs() > 0.5 &&
          _jumpAdjustments < _maxJumpAdjustments) {
        _jumpAdjustments++;
        _pendingScrollOffset = clamped;
        controller.jumpTo(clamped);
        WidgetsBinding.instance.addPostFrameCallback(_finishJump);
        return;
      }
    }
    setState(() => _phase = _InitialScrollPhase.ready);
  }

  Future<void> _togglePinStop(RouteStop stop, String displayName) async {
    final wasPinned = widget.homeStore.isStopPinned(stop);
    if (wasPinned) {
      AppHaptics.unpin();
    } else {
      AppHaptics.pin();
    }
    final pinned = await widget.homeStore.toggleStop(stop);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(pinned ? '已置頂「$displayName」到主頁' : '已取消置頂「$displayName」'),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            color: tokens.cardSurface,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: tokens.cardBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      RouteBadge(number: widget.route.number),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${widget.route.origin} → ${widget.route.destination}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      MetaChip(label: widget.route.direction.label),
                      MetaChip(label: widget.route.serviceLabel),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (widget.catalog.warning case final String warning)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: DataNotice(message: warning),
            ),
          if (widget.result.warning case final String warning)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: DataNotice(message: warning),
            ),
          if (widget.etaError case final String error)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                decoration: BoxDecoration(
                  color: tokens.freshnessStale.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: tokens.freshnessStale.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 20,
                      color: tokens.freshnessStale,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.arrivalsBySeq == null
                            ? '未能取得到站時間。$error'
                            : '更新失敗，以上為上次成功取得的資料。$error',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: widget.etaLoading
                          ? null
                          : () {
                              AppHaptics.refresh();
                              widget.onRetryEtas();
                            },
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.freshnessStale,
                      ),
                      child: const Text('重試'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStopPlaceholder(
    RouteStop stop,
    ({String raw, String name, String? code}) parsed, {
    Key? key,
    required bool highlighted,
    required bool isClosest,
    required String? closestDistanceLabel,
    required double maxContentWidth,
  }) {
    final arrivalsBySeq = widget.arrivalsBySeq;
    return StopEtaPlaceholder(
      key: key,
      stop: stop,
      stopName: parsed.raw,
      displayName: parsed.name,
      stopCode: parsed.code,
      highlighted: highlighted,
      isClosest: isClosest,
      closestDistanceLabel: closestDistanceLabel,
      hasTrailing: true,
      trailingWidth: _liveActivitySupported ? 72 : 36,
      reserveSecondRow: arrivalsBySeq == null
          ? true
          : hasSecondaryArrivalText(arrivalsBySeq[stop.sequence]),
      maxContentWidth: maxContentWidth,
    );
  }

  @override
  Widget build(BuildContext context) {
    final stops = widget.result.data;
    final closestIndex = _closestStop?.index ?? -1;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxContentWidth =
            (constraints.maxWidth - _listPadding * 2 - 8 - 29)
                .clamp(0.0, double.infinity)
                .toDouble();
        if (_phase == _InitialScrollPhase.measuring) {
          return IgnorePointer(
            child: Opacity(
              opacity: 0,
              child: SingleChildScrollView(
                controller: _measureController,
                padding: const EdgeInsets.all(_listPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context),
                    for (var i = 0; i < stops.length; i++)
                      Padding(
                        key: i == _initialScrollIndex
                            ? _targetKey
                            : i == _initialScrollIndex - 1
                            ? _prev1Key
                            : i == _initialScrollIndex - 2
                            ? _prev2Key
                            : null,
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _buildStopPlaceholder(
                          stops[i],
                          _parsedStops[i],
                          highlighted: i == _targetStopIndex,
                          isClosest: i == closestIndex,
                          closestDistanceLabel: i == closestIndex
                              ? _closestDistanceLabel
                              : null,
                          maxContentWidth: maxContentWidth,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        final ready = _phase == _InitialScrollPhase.ready;
        final tokens = BusTrackerTheme.of(context);
        final theme = Theme.of(context);
        final liveContent = IgnorePointer(
          ignoring: !ready,
          child: Opacity(
            opacity: ready ? 1 : 0,
            child: RefreshIndicator(
              onRefresh: () {
                AppHaptics.refresh();
                return widget.onRefreshEtas();
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth != 0) return false;
                  if (isUserScrollNotification(notification)) {
                    _userHasScrolled = true;
                  }
                  if (notification is ScrollStartNotification) {
                    widget.onScrollingChanged(true);
                  } else if (notification is ScrollEndNotification) {
                    widget.onScrollingChanged(false);
                  }
                  return false;
                },
                child: ListView.builder(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(_listPadding),
                  itemCount: stops.isEmpty ? 2 : stops.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) return _buildHeader(context);
                    if (stops.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            '這個方向目前沒有站點資料。',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }
                    final stopIndex = index - 1;
                    final stop = stops[stopIndex];
                    final parsed = _parsedStops[stopIndex];
                    final isTargetStop = stopIndex == _targetStopIndex;
                    final isClosestStop = stopIndex == closestIndex;
                    final Key? liveItemKey;
                    if (ready && _targetStopIndex < 0 && closestIndex >= 0) {
                      liveItemKey = stopIndex == closestIndex
                          ? _liveClosestKey
                          : stopIndex == closestIndex - 1
                          ? _liveClosestPrev1Key
                          : stopIndex == closestIndex - 2
                          ? _liveClosestPrev2Key
                          : null;
                    } else {
                      liveItemKey = null;
                    }
                    final arrivalsBySeq = widget.arrivalsBySeq;
                    return Padding(
                      key: liveItemKey,
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ready
                          ? EtaCardView(
                              key: ValueKey(stop.key),
                              route: widget.route,
                              stop: stop,
                              stopDisplayName: parsed.name,
                              stopCode: parsed.code,
                              arrivals: arrivalsBySeq == null
                                  ? null
                                  : (arrivalsBySeq[stop.sequence] ??
                                        const <BusArrival>[]),
                              updatedAt: widget.updatedAt,
                              lastAttemptAt: widget.lastAttemptAt,
                              now: widget.service.now,
                              error: widget.etaError,
                              showInlineError: false,
                              loading: widget.etaLoading,
                              clockListenable: widget.clockListenable,
                              showRoute: false,
                              highlighted: isTargetStop,
                              isClosest: isClosestStop,
                              closestDistanceLabel: isClosestStop
                                  ? _closestDistanceLabel
                                  : null,
                              onTap: () => widget.onOpenStopMap(stop),
                              maxContentWidth: maxContentWidth,
                              liveActivityController:
                                  widget.liveActivityController,
                              trailing: ListenableBuilder(
                                listenable: widget.homeStore,
                                builder: (context, _) {
                                  final loaded = widget.homeStore.loaded;
                                  final pinned =
                                      loaded &&
                                      widget.homeStore.isStopPinned(stop);
                                  return IconButton(
                                    tooltip: pinned ? '取消置頂站點' : '置頂站點到主頁',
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
                                            _togglePinStop(stop, parsed.name),
                                          )
                                        : null,
                                  );
                                },
                              ),
                            )
                          : _buildStopPlaceholder(
                              stop,
                              parsed,
                              key: ValueKey('placeholder-${stop.key}'),
                              highlighted: isTargetStop,
                              isClosest: isClosestStop,
                              closestDistanceLabel: isClosestStop
                                  ? _closestDistanceLabel
                                  : null,
                              maxContentWidth: maxContentWidth,
                            ),
                    );
                  },
                ),
              ),
            ),
          ),
        );

        return Stack(
          children: [
            liveContent,
            if (_measuringClosestStop && ready && closestIndex >= 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Opacity(
                      opacity: 0,
                      child: SingleChildScrollView(
                        controller: _closestMeasureController,
                        padding: const EdgeInsets.all(_listPadding),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildHeader(context),
                            for (var i = 0; i < stops.length; i++)
                              Padding(
                                key: i == closestIndex
                                    ? _closestMeasureTargetKey
                                    : i == closestIndex - 1
                                    ? _closestMeasurePrev1Key
                                    : i == closestIndex - 2
                                    ? _closestMeasurePrev2Key
                                    : null,
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _buildStopPlaceholder(
                                  stops[i],
                                  _parsedStops[i],
                                  highlighted: i == _targetStopIndex,
                                  isClosest: i == closestIndex,
                                  closestDistanceLabel: i == closestIndex
                                      ? _closestDistanceLabel
                                      : null,
                                  maxContentWidth: maxContentWidth,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
