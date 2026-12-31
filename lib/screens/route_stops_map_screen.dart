import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../live_activity_service.dart';
import '../location_service.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/bus_ui.dart';
import '../widgets/eta_card.dart' show LiveActivityToggleButton;
import '../widgets/eta_freshness.dart';
import '../widgets/eta_sound_wave_bar.dart';

/// Location tracking state on [RouteStopsMapScreen].
enum MapTrackingMode {
  /// Default state: GPS hardware and map location layer are completely off.
  off,

  /// Checking permissions / fetching initial position fix before streaming.
  requesting,

  /// Active foreground stream with camera auto-following the user.
  following,

  /// Active foreground stream while the user manually inspects the map.
  freePan,
}

/// Snapshot returned to `RouteDetailsScreen` when popping the map route.
typedef RouteStopsMapResult = ({
  Map<int, List<BusArrival>>? arrivalsBySeq,
  DateTime? updatedAt,
  DateTime? lastAttemptAt,
  String? etaError,
});

typedef _PendingMapEta = ({
  Map<int, List<BusArrival>>? arrivalsBySeq,
  DateTime? updatedAt,
  String? error,
});

typedef _MarkerIconKey = ({
  int sequence,
  bool selected,
  bool isDark,
  bool isLwb,
  double pixelRatio,
});

/// Interactive Google Maps view of all stops along a directional [BusRoute].
class RouteStopsMapScreen extends StatefulWidget {
  const RouteStopsMapScreen({
    super.key,
    required this.route,
    required this.catalog,
    required this.stops,
    required this.initialStop,
    required this.service,
    required this.homeStore,
    required this.locationService,
    this.liveActivityController,
    this.tabActiveListenable,
    this.initialArrivalsBySeq,
    this.initialUpdatedAt,
    this.initialLastAttemptAt,
    this.initialEtaError,
    this.onEtaSnapshot,
  });

  final BusRoute route;
  final CachedData<Catalog> catalog;
  final List<RouteStop> stops;
  final RouteStop initialStop;
  final BusService service;
  final HomeStore homeStore;
  final LocationService locationService;
  final LiveActivityController? liveActivityController;
  final ValueListenable<bool>? tabActiveListenable;
  final Map<int, List<BusArrival>>? initialArrivalsBySeq;
  final DateTime? initialUpdatedAt;
  final DateTime? initialLastAttemptAt;
  final String? initialEtaError;
  final ValueChanged<RouteStopsMapResult>? onEtaSnapshot;

  @override
  State<RouteStopsMapScreen> createState() => _RouteStopsMapScreenState();
}

class _RouteStopsMapScreenState extends State<RouteStopsMapScreen>
    with WidgetsBindingObserver {
  static const _defaultStopZoom = 16.5;
  static const _hongKongFallbackCenter = LatLng(22.3193, 114.1694);
  static const _darkMapStyleJson = '''
[
  {"elementType": "geometry", "stylers": [{"color": "#1d222c"}]},
  {"elementType": "labels.text.fill", "stylers": [{"color": "#9ca3af"}]},
  {"elementType": "labels.text.stroke", "stylers": [{"color": "#111827"}]},
  {"featureType": "administrative.locality", "elementType": "labels.text.fill", "stylers": [{"color": "#d1d5db"}]},
  {"featureType": "poi", "elementType": "labels.text.fill", "stylers": [{"color": "#6b7280"}]},
  {"featureType": "poi.park", "elementType": "geometry", "stylers": [{"color": "#182623"}]},
  {"featureType": "road", "elementType": "geometry", "stylers": [{"color": "#2b3240"}]},
  {"featureType": "road", "elementType": "geometry.stroke", "stylers": [{"color": "#1f2530"}]},
  {"featureType": "road.highway", "elementType": "geometry", "stylers": [{"color": "#394254"}]},
  {"featureType": "transit", "elementType": "geometry", "stylers": [{"color": "#252c38"}]},
  {"featureType": "water", "elementType": "geometry", "stylers": [{"color": "#0f172a"}]}
]
''';

  late RouteStop _selectedStop;
  final _wheelKey = GlobalKey();
  late final FixedExtentScrollController _wheelController;
  final ScrollController _landscapeListController = ScrollController();
  bool? _lastIsSideBySide;
  double _landscapeItemExtent = 78.0;
  bool _suppressWheelChange = false;
  int _wheelSyncToken = 0;
  Timer? _wheelCameraDebounceTimer;
  late final List<({RouteStop stop, LatLng point, String name, String? code})>
  _validStopPoints;

  GoogleMapController? _mapController;
  double _currentZoom = _defaultStopZoom;
  bool _initialFitScheduled = false;
  bool _showingWholeRoute = false;
  double? _zoomBeforeOverview;

  // Battery-optimized tracking state: strictly off by default.
  MapTrackingMode _trackingMode = MapTrackingMode.off;
  bool _locationSuspendedByLifecycle = false;
  StreamSubscription<Position>? _positionSubscription;
  LatLng? _lastUserLatLng;
  bool _expectingProgrammaticMoveStart = false;
  Timer? _programmaticMoveGuardTimer;

  // Foreground-aware ETA & clock polling.
  bool _isResumed = true;
  bool _tabActive = true;
  bool _isCameraMoving = false;
  bool _clockMissedDuringCameraMove = false;
  Timer? _clockTimer;
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  Map<int, List<BusArrival>>? _arrivalsBySeq;
  DateTime? _updatedAt;
  DateTime? _lastAttemptAt;
  String? _etaError;
  bool _etaLoading = false;
  _PendingMapEta? _pendingEtaResult;
  int _etaRequestId = 0;
  Completer<void>? _etaInFlight;

  // DPI-aware custom marker cache shared across screen opens to prevent
  // redundant PNG encoding and per-icon setState storms.
  static final Map<_MarkerIconKey, BitmapDescriptor> _sharedMarkerIcons = {};
  static final Map<_MarkerIconKey, Future<BitmapDescriptor?>>
  _inFlightMarkerIcons = {};
  int _markerIconVersion = 0;
  int _prewarmGeneration = 0;

  Set<Marker>? _cachedMarkers;
  ({
    String selectedKey,
    bool isDark,
    bool isLwb,
    double pixelRatio,
    int iconVersion,
  })?
  _cachedMarkersKey;
  Set<Polyline>? _cachedPolylines;
  ({bool isDark, bool isLwb})? _cachedPolylinesKey;

  bool get _isPollingActive => _isResumed && _tabActive;

  bool get _isLocationSuspended => _locationSuspendedByLifecycle || !_tabActive;

  bool get _isMyLocationEnabled =>
      !_isLocationSuspended &&
      (_trackingMode == MapTrackingMode.following ||
          _trackingMode == MapTrackingMode.freePan);

  bool get _isLwbRoute {
    final arrivals = _arrivalsBySeq;
    if (arrivals == null) return false;
    for (final list in arrivals.values) {
      for (final arrival in list) {
        if (arrival.company == 'LWB') return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _isResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _tabActive = widget.tabActiveListenable?.value ?? true;
    widget.tabActiveListenable?.addListener(_onTabActiveChanged);
    _locationSuspendedByLifecycle =
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached;

    _selectedStop = widget.initialStop;
    final initialIndex = math.max(
      0,
      widget.stops.indexWhere((s) => s.key == _selectedStop.key),
    );
    _wheelController = FixedExtentScrollController(initialItem: initialIndex);
    _arrivalsBySeq = widget.initialArrivalsBySeq;
    _updatedAt = widget.initialUpdatedAt;
    _lastAttemptAt = widget.initialLastAttemptAt;
    _etaError = widget.initialEtaError;

    _validStopPoints = _buildValidStopPoints();
    _syncEtaPolling(initializing: true);
  }

  List<({RouteStop stop, LatLng point, String name, String? code})>
  _buildValidStopPoints() {
    final stopsById = widget.catalog.data.stopsById;
    final items =
        <({RouteStop stop, LatLng point, String name, String? code})>[];
    for (final stop in widget.stops) {
      final busStop = stopsById[stop.stopId];
      if (busStop == null || !busStop.hasLocation) continue;
      final parsed = BusStop.splitStopName(busStop.name);
      items.add((
        stop: stop,
        point: LatLng(busStop.latitude!, busStop.longitude!),
        name: parsed.name,
        code: parsed.code,
      ));
    }
    return items;
  }

  LatLng? _latLngForStop(RouteStop stop) {
    final busStop = widget.catalog.data.stopsById[stop.stopId];
    if (busStop == null || !busStop.hasLocation) return null;
    return LatLng(busStop.latitude!, busStop.longitude!);
  }

  ({String name, String? code}) _parsedStopInfo(RouteStop stop) {
    final raw =
        widget.catalog.data.stopsById[stop.stopId]?.name ??
        '站名未提供（${stop.stopId}）';
    return BusStop.splitStopName(raw);
  }

  @override
  void didUpdateWidget(RouteStopsMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabActiveListenable != widget.tabActiveListenable) {
      oldWidget.tabActiveListenable?.removeListener(_onTabActiveChanged);
      widget.tabActiveListenable?.addListener(_onTabActiveChanged);
      _onTabActiveChanged();
    }
  }

  void _onTabActiveChanged() {
    final active = widget.tabActiveListenable?.value ?? true;
    if (_tabActive == active) return;
    _tabActive = active;
    if (!active) {
      unawaited(_positionSubscription?.cancel());
      _positionSubscription = null;
      _stopEtaTimers();
      _isCameraMoving = false;
      _clockMissedDuringCameraMove = false;
      final pending = _pendingEtaResult;
      if (pending != null) {
        _pendingEtaResult = null;
        _etaLoading = false;
        _applyPendingEtaResult(pending);
      }
      if (mounted) {
        setState(() {});
      }
      return;
    }
    _syncEtaPolling();
    if (mounted) {
      _clockTick.value++;
      setState(() {});
    }
    if (_isResumed &&
        !_locationSuspendedByLifecycle &&
        (_trackingMode == MapTrackingMode.following ||
            _trackingMode == MapTrackingMode.freePan)) {
      unawaited(_resumeTrackingAfterForeground());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prewarmMarkerIcons();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_isResumed != resumed) {
      _isResumed = resumed;
      if (!resumed) {
        _isCameraMoving = false;
        _clockMissedDuringCameraMove = false;
        final pending = _pendingEtaResult;
        if (pending != null) {
          _pendingEtaResult = null;
          _etaLoading = false;
          _applyPendingEtaResult(pending);
        }
      }
      _syncEtaPolling();
      if (_isResumed && mounted) {
        _clockTick.value++;
      }
    }

    // Suspend location ONLY on hidden/paused/detached, never on inactive
    // (such as during the WhenInUse OS permission dialog).
    final shouldSuspendLocation =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;

    if (shouldSuspendLocation && !_locationSuspendedByLifecycle) {
      unawaited(_positionSubscription?.cancel());
      _positionSubscription = null;
      if (mounted) {
        setState(() => _locationSuspendedByLifecycle = true);
      } else {
        _locationSuspendedByLifecycle = true;
      }
    } else if (resumed && _locationSuspendedByLifecycle) {
      if (mounted) {
        setState(() => _locationSuspendedByLifecycle = false);
      } else {
        _locationSuspendedByLifecycle = false;
      }
      if (_trackingMode == MapTrackingMode.following ||
          _trackingMode == MapTrackingMode.freePan) {
        unawaited(_resumeTrackingAfterForeground());
      }
    }
  }

  Future<void> _resumeTrackingAfterForeground() async {
    final failure = await widget.locationService.ensureServiceAndPermission(
      requestPermission: false,
    );
    if (!mounted || _isLocationSuspended) return;
    if (_trackingMode != MapTrackingMode.following &&
        _trackingMode != MapTrackingMode.freePan) {
      return;
    }
    if (failure != null) {
      _stopTracking();
      _showLocationFailureSnackBar(failure);
      return;
    }
    _startPositionStream();
    if (_trackingMode == MapTrackingMode.following) {
      final cached = _lastUserLatLng;
      if (cached != null) {
        _animateToPoint(cached);
      }
      final result = await widget.locationService.getCurrentLocation(
        requestPermission: false,
      );
      if (!mounted ||
          _isLocationSuspended ||
          _trackingMode != MapTrackingMode.following) {
        return;
      }
      if (result is LocationSuccess) {
        final pos = LatLng(result.latitude, result.longitude);
        _lastUserLatLng = pos;
        _animateToPoint(pos);
      }
    }
  }

  @override
  void dispose() {
    widget.onEtaSnapshot?.call(_buildResult());
    widget.tabActiveListenable?.removeListener(_onTabActiveChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stopEtaTimers();
    _etaRequestId++;
    _completeEtaInFlight();
    _programmaticMoveGuardTimer?.cancel();
    _programmaticMoveGuardTimer = null;
    _wheelCameraDebounceTimer?.cancel();
    _wheelCameraDebounceTimer = null;
    unawaited(_positionSubscription?.cancel());
    _positionSubscription = null;
    _wheelController.dispose();
    _landscapeListController.dispose();
    _clockTick.dispose();
    // GoogleMap's internal State owns and disposes its GoogleMapController.
    _mapController = null;
    super.dispose();
  }

  // --- ETA Polling ---

  EtaFreshnessState _evaluateFreshness() {
    return EtaFreshnessState.evaluate(
      now: widget.service.now(),
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      loading: _etaLoading,
      hasError: _etaError != null,
    );
  }

  void _syncEtaPolling({bool initializing = false}) {
    if (!_isPollingActive) {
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
      if (!mounted || !_isPollingActive) return;
      if (_isCameraMoving) {
        _clockMissedDuringCameraMove = true;
        return;
      }
      _clockTick.value++;
      _onFreshnessTick();
    });
  }

  void _stopEtaTimers() {
    _clockTimer?.cancel();
    _clockTimer = null;
  }

  void _onFreshnessTick({bool initializing = false}) {
    if (!mounted || !_isPollingActive || _isCameraMoving) return;
    if (_evaluateFreshness().shouldAutoRefetch) {
      unawaited(_refreshEtas(initializing: initializing));
    }
  }

  void _applyPendingEtaResult(_PendingMapEta pending) {
    if (pending.error != null) {
      _etaError = pending.error;
    } else if (pending.arrivalsBySeq != null) {
      _arrivalsBySeq = pending.arrivalsBySeq;
      _updatedAt = pending.updatedAt;
      _etaError = null;
    }
  }

  void _completeEtaInFlight() {
    final inFlight = _etaInFlight;
    _etaInFlight = null;
    if (inFlight != null && !inFlight.isCompleted) {
      inFlight.complete();
    }
  }

  Future<void> _refreshEtas({bool initializing = false}) {
    if (!mounted || !_isPollingActive) return Future<void>.value();
    final existing = _etaInFlight;
    if (existing != null) return existing.future;

    final requestId = ++_etaRequestId;
    final completer = Completer<void>();
    _etaInFlight = completer;
    if (initializing) {
      _etaLoading = true;
    } else {
      setState(() => _etaLoading = true);
    }
    unawaited(_runRefreshEtas(requestId, completer));
    return completer.future;
  }

  Future<void> _runRefreshEtas(int requestId, Completer<void> completer) async {
    Map<int, List<BusArrival>>? nextArrivals;
    DateTime? nextUpdatedAt;
    String? nextError;
    try {
      nextArrivals = await widget.service.fetchRouteEtas(widget.route);
      if (!mounted || requestId != _etaRequestId) return;
      final fetchedAt = widget.service.now();
      _lastAttemptAt = fetchedAt;
      nextUpdatedAt = fetchedAt;
      final liveActivity = widget.liveActivityController;
      if (liveActivity != null &&
          liveActivity.isSupported &&
          liveActivity.activeCount > 0) {
        for (final stop in widget.stops) {
          if (liveActivity.isTracking(stop)) {
            liveActivity.recordArrivals(
              stop,
              nextArrivals[stop.sequence] ?? const <BusArrival>[],
              fetchedAt,
            );
          }
        }
      }
    } on BusDataException catch (error) {
      if (!mounted || requestId != _etaRequestId) return;
      _lastAttemptAt = widget.service.now();
      nextError = error.message;
    } finally {
      final isCurrent = mounted && requestId == _etaRequestId;
      if (identical(_etaInFlight, completer)) {
        _etaInFlight = null;
      }
      if (isCurrent) {
        final pending = (
          arrivalsBySeq: nextArrivals,
          updatedAt: nextUpdatedAt,
          error: nextError,
        );
        if (_isCameraMoving) {
          _pendingEtaResult = pending;
        } else {
          _pendingEtaResult = null;
          final wasLwb = _isLwbRoute;
          setState(() {
            _etaLoading = false;
            _applyPendingEtaResult(pending);
          });
          if (_isLwbRoute != wasLwb) {
            _prewarmMarkerIcons();
          }
        }
        widget.onEtaSnapshot?.call(_buildResult());
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  RouteStopsMapResult _buildResult() {
    final pending = _pendingEtaResult;
    if (pending != null) {
      if (pending.error != null) {
        return (
          arrivalsBySeq: _arrivalsBySeq,
          updatedAt: _updatedAt,
          lastAttemptAt: _lastAttemptAt,
          etaError: pending.error,
        );
      }
      if (pending.arrivalsBySeq != null) {
        return (
          arrivalsBySeq: pending.arrivalsBySeq,
          updatedAt: pending.updatedAt,
          lastAttemptAt: _lastAttemptAt,
          etaError: null,
        );
      }
    }
    return (
      arrivalsBySeq: _arrivalsBySeq,
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      etaError: _etaError,
    );
  }

  // --- Camera & Map Controls ---

  void _animateCamera(CameraUpdate update) {
    final controller = _mapController;
    if (controller == null) return;
    _expectingProgrammaticMoveStart = true;
    _programmaticMoveGuardTimer?.cancel();
    _programmaticMoveGuardTimer = Timer(const Duration(milliseconds: 400), () {
      _expectingProgrammaticMoveStart = false;
    });
    unawaited(controller.animateCamera(update));
  }

  void _animateToPoint(
    LatLng point, {
    double? minZoom,
    bool resetOrientation = false,
  }) {
    final targetZoom = math.max(_currentZoom, minZoom ?? _defaultStopZoom);
    _currentZoom = targetZoom;
    if (resetOrientation) {
      _animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: point, zoom: targetZoom),
        ),
      );
      return;
    }
    _animateCamera(CameraUpdate.newLatLngZoom(point, targetZoom));
  }

  Future<void> _syncCameraZoom() async {
    final controller = _mapController;
    if (controller == null) return;
    try {
      final zoom = await controller.getZoomLevel();
      if (!mounted) return;
      _currentZoom = zoom;
      if (_showingWholeRoute && zoom >= 15.0) {
        setState(() {
          _showingWholeRoute = false;
          _zoomBeforeOverview = null;
        });
      }
    } on PlatformException {
      // Ignore zoom reads if the native map view was disposed mid-flight.
    } on MissingPluginException {
      // Ignore in non-native environments.
    }
  }

  void _onCameraIdle() {
    _isCameraMoving = false;
    final pending = _pendingEtaResult;
    if (pending != null && mounted) {
      _pendingEtaResult = null;
      _clockMissedDuringCameraMove = false;
      final wasLwb = _isLwbRoute;
      setState(() {
        _etaLoading = false;
        _applyPendingEtaResult(pending);
      });
      if (_isLwbRoute != wasLwb) {
        _prewarmMarkerIcons();
      }
      widget.onEtaSnapshot?.call(_buildResult());
    } else if (_clockMissedDuringCameraMove && mounted) {
      _clockMissedDuringCameraMove = false;
      _clockTick.value++;
    }
    _onFreshnessTick();
    unawaited(_syncCameraZoom());
  }

  void _fitRouteStops(List<LatLng> points) {
    if (points.isEmpty) return;
    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    if ((maxLat - minLat).abs() < 1e-7 && (maxLng - minLng).abs() < 1e-7) {
      _currentZoom = _defaultStopZoom;
      _animateCamera(
        CameraUpdate.newLatLngZoom(points.first, _defaultStopZoom),
      );
      return;
    }
    _animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        56,
      ),
    );
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
    if (_latLngForStop(_selectedStop) == null &&
        !_initialFitScheduled &&
        _validStopPoints.isNotEmpty) {
      _initialFitScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _mapController == null) return;
        _fitRouteStops(_validStopPoints.map((e) => e.point).toList());
      });
    }
  }

  void _breakFollowModeIfNeeded() {
    if (_trackingMode == MapTrackingMode.following) {
      _trackingMode = MapTrackingMode.freePan;
    }
  }

  void _syncWheelToStop(RouteStop stop, {bool animate = true}) {
    final targetIndex = widget.stops.indexWhere((s) => s.key == stop.key);
    if (targetIndex < 0 || !_wheelController.hasClients) return;
    final currentIndex = _wheelController.selectedItem;
    if (currentIndex == targetIndex) return;
    _suppressWheelChange = true;
    final token = ++_wheelSyncToken;
    if (animate && (targetIndex - currentIndex).abs() <= 4) {
      unawaited(
        _wheelController
            .animateToItem(
              targetIndex,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted && token == _wheelSyncToken) {
                _suppressWheelChange = false;
              }
            }),
      );
    } else {
      _wheelController.jumpToItem(targetIndex);
      _suppressWheelChange = false;
    }
  }

  void _syncLandscapeListToStop(RouteStop stop, {bool animate = true}) {
    final targetIndex = widget.stops.indexWhere((s) => s.key == stop.key);
    if (targetIndex < 0 || !_landscapeListController.hasClients) return;
    final pos = _landscapeListController.position;
    if (!pos.hasContentDimensions || _landscapeItemExtent <= 0) return;
    final rawOffset =
        targetIndex * _landscapeItemExtent -
        (pos.viewportDimension - _landscapeItemExtent) / 2;
    final clamped = rawOffset
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((pos.pixels - clamped).abs() < 2.0) return;
    if (animate) {
      unawaited(
        _landscapeListController.animateTo(
          clamped,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _landscapeListController.jumpTo(clamped);
    }
  }

  void _animateSelectedStopCamera() {
    final point = _latLngForStop(_selectedStop);
    if (point != null) {
      _animateToPoint(point);
    }
  }

  void _onWheelItemChanged(int index) {
    if (_suppressWheelChange || index < 0 || index >= widget.stops.length) {
      return;
    }
    final stop = widget.stops[index];
    if (stop.key == _selectedStop.key) return;
    _selectStop(
      stop,
      animate: false,
      syncWheel: false,
      haptic: AppHaptics.keyTap,
    );
    _wheelCameraDebounceTimer?.cancel();
    _wheelCameraDebounceTimer = Timer(const Duration(milliseconds: 95), () {
      if (!mounted) return;
      _animateSelectedStopCamera();
    });
  }

  void _onWheelScrollEnd() {
    if (_wheelCameraDebounceTimer?.isActive ?? false) {
      _wheelCameraDebounceTimer?.cancel();
      _wheelCameraDebounceTimer = null;
      _animateSelectedStopCamera();
    }
  }

  void _selectStop(
    RouteStop stop, {
    bool animate = true,
    bool syncWheel = true,
    VoidCallback haptic = AppHaptics.keyTap,
  }) {
    haptic();
    if (animate) {
      _wheelCameraDebounceTimer?.cancel();
      _wheelCameraDebounceTimer = null;
    }
    if (stop.key == _selectedStop.key) {
      if (syncWheel) {
        _syncWheelToStop(stop);
        _syncLandscapeListToStop(stop);
      }
      if (_showingWholeRoute || _trackingMode == MapTrackingMode.following) {
        setState(() {
          _showingWholeRoute = false;
          _zoomBeforeOverview = null;
          _breakFollowModeIfNeeded();
        });
      } else {
        _zoomBeforeOverview = null;
      }
      if (animate) {
        final point = _latLngForStop(stop);
        if (point != null) {
          _animateToPoint(point);
        }
      }
      return;
    }

    final previousStop = _selectedStop;
    setState(() {
      _showingWholeRoute = false;
      _zoomBeforeOverview = null;
      _breakFollowModeIfNeeded();
      _selectedStop = stop;
    });
    if (syncWheel) {
      _syncWheelToStop(stop);
      _syncLandscapeListToStop(stop);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isLwb = _isLwbRoute;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final nextSelectedKey = (
      sequence: stop.sequence,
      selected: true,
      isDark: isDark,
      isLwb: isLwb,
      pixelRatio: pixelRatio,
    );
    final prevUnselectedKey = (
      sequence: previousStop.sequence,
      selected: false,
      isDark: isDark,
      isLwb: isLwb,
      pixelRatio: pixelRatio,
    );
    if (!_sharedMarkerIcons.containsKey(nextSelectedKey) ||
        !_sharedMarkerIcons.containsKey(prevUnselectedKey)) {
      _prewarmMarkerIcons();
    }

    if (animate) {
      final point = _latLngForStop(stop);
      if (point != null) {
        _animateToPoint(point);
      }
    }
  }

  void _recenterOnSelectedStop() {
    final point = _latLngForStop(_selectedStop);
    if (point == null) return;
    AppHaptics.keyTap();
    final targetZoom = math.max(
      _zoomBeforeOverview ?? _defaultStopZoom,
      _defaultStopZoom,
    );
    if (_showingWholeRoute || _trackingMode == MapTrackingMode.following) {
      setState(() {
        _showingWholeRoute = false;
        _zoomBeforeOverview = null;
        _breakFollowModeIfNeeded();
      });
    } else {
      _zoomBeforeOverview = null;
    }
    _animateToPoint(point, minZoom: targetZoom, resetOrientation: true);
  }

  void _fitAllRouteStops() {
    if (_validStopPoints.isEmpty) return;
    AppHaptics.keyTap();
    _zoomBeforeOverview = math.max(_currentZoom, _defaultStopZoom);
    setState(() {
      _showingWholeRoute = true;
      _breakFollowModeIfNeeded();
    });
    _fitRouteStops(_validStopPoints.map((e) => e.point).toList());
  }

  // --- Battery-Optimized Tracking Mode ---

  Future<void> _enableTracking() async {
    if (_trackingMode == MapTrackingMode.requesting) return;
    AppHaptics.editToggle();
    setState(() => _trackingMode = MapTrackingMode.requesting);

    final result = await widget.locationService.getCurrentLocation(
      requestPermission: true,
    );
    if (!mounted || _trackingMode != MapTrackingMode.requesting) return;

    switch (result) {
      case LocationFailure():
        setState(() => _trackingMode = MapTrackingMode.off);
        _showLocationFailureSnackBar(result);
      case LocationSuccess():
        final userLatLng = LatLng(result.latitude, result.longitude);
        _lastUserLatLng = userLatLng;
        setState(() => _trackingMode = MapTrackingMode.following);
        if (!_isLocationSuspended) {
          _startPositionStream();
          _animateToPoint(userLatLng);
        }
    }
  }

  void _recenterFollowingUser() {
    AppHaptics.editToggle();
    final cached = _lastUserLatLng;
    if (cached == null) {
      unawaited(_enableTracking());
      return;
    }
    setState(() => _trackingMode = MapTrackingMode.following);
    if (!_isLocationSuspended && _positionSubscription == null) {
      _startPositionStream();
    }
    _animateToPoint(cached);
  }

  void _stopTracking() {
    unawaited(_positionSubscription?.cancel());
    _positionSubscription = null;
    if (mounted) {
      setState(() => _trackingMode = MapTrackingMode.off);
    } else {
      _trackingMode = MapTrackingMode.off;
    }
  }

  void _startPositionStream() {
    unawaited(_positionSubscription?.cancel());
    _positionSubscription = widget.locationService
        .positionStream(distanceFilterMeters: 12)
        .listen(
          (position) {
            if (!mounted || _isLocationSuspended) return;
            final nextPoint = LatLng(position.latitude, position.longitude);
            _lastUserLatLng = nextPoint;
            if (_trackingMode == MapTrackingMode.following) {
              _animateCamera(CameraUpdate.newLatLng(nextPoint));
            }
          },
          onError: (Object error) {
            if (!mounted) return;
            _stopTracking();
            _showLocationFailureSnackBar(
              widget.locationService.classifyError(error),
            );
          },
        );
  }

  void _showLocationFailureSnackBar(LocationFailure failure) {
    if (!mounted) return;
    final String message;
    String? actionLabel;
    VoidCallback? actionCallback;
    switch (failure.kind) {
      case LocationFailureKind.serviceDisabled:
        message = '未開啟定位服務';
        actionLabel = '開啟定位設定';
        actionCallback = () =>
            unawaited(widget.locationService.openLocationSettings());
      case LocationFailureKind.permissionDenied:
        message = '需要「使用 App 期間」定位權限才能開啟定位追蹤。';
      case LocationFailureKind.permissionDeniedForever:
        message = '定位權限已被停用，請前往系統設定開啟。';
        actionLabel = '前往設定';
        actionCallback = () =>
            unawaited(widget.locationService.openAppSettings());
      case LocationFailureKind.unavailable:
        message = failure.message ?? '無法取得目前位置，請稍後重試。';
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: actionLabel != null && actionCallback != null
            ? SnackBarAction(label: actionLabel, onPressed: actionCallback)
            : null,
      ),
    );
  }

  // --- Pin Action ---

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

  // --- Custom DPI-Aware Sequence Marker Bitmaps ---

  void _prewarmMarkerIcons() {
    if (!mounted || _validStopPoints.isEmpty) return;
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isLwb = _isLwbRoute;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final accent = isLwb ? tokens.lwbAccent : tokens.kmbAccent;
    final gen = ++_prewarmGeneration;
    unawaited(
      _runPrewarmMarkerIcons(
        gen: gen,
        isDark: isDark,
        isLwb: isLwb,
        pixelRatio: pixelRatio,
        accent: accent,
        tokens: tokens,
      ),
    );
  }

  Future<void> _runPrewarmMarkerIcons({
    required int gen,
    required bool isDark,
    required bool isLwb,
    required double pixelRatio,
    required Color accent,
    required BusTrackerTheme tokens,
  }) async {
    final phase1Futures = <Future<BitmapDescriptor?>>[];
    final phase2Entries = <({RouteStop stop, _MarkerIconKey key})>[];

    for (final item in _validStopPoints) {
      final isSelected = item.stop.key == _selectedStop.key;
      final visibleKey = (
        sequence: item.stop.sequence,
        selected: isSelected,
        isDark: isDark,
        isLwb: isLwb,
        pixelRatio: pixelRatio,
      );
      if (!_sharedMarkerIcons.containsKey(visibleKey)) {
        phase1Futures.add(
          _ensureMarkerIcon(visibleKey, accent: accent, tokens: tokens),
        );
      }

      final alternateKey = (
        sequence: item.stop.sequence,
        selected: !isSelected,
        isDark: isDark,
        isLwb: isLwb,
        pixelRatio: pixelRatio,
      );
      if (!_sharedMarkerIcons.containsKey(alternateKey)) {
        phase2Entries.add((stop: item.stop, key: alternateKey));
      }
    }

    if (phase1Futures.isNotEmpty) {
      await Future.wait(phase1Futures);
      if (!mounted || gen != _prewarmGeneration) return;
      setState(() => _markerIconVersion++);
    }

    if (phase2Entries.isNotEmpty) {
      await Future.wait(
        phase2Entries.map(
          (entry) =>
              _ensureMarkerIcon(entry.key, accent: accent, tokens: tokens),
        ),
      );
      if (!mounted || gen != _prewarmGeneration) return;
      final affectsCurrentView = phase2Entries.any(
        (entry) => entry.key.selected == (entry.stop.key == _selectedStop.key),
      );
      if (affectsCurrentView) {
        setState(() => _markerIconVersion++);
      }
    }
  }

  Future<BitmapDescriptor?> _ensureMarkerIcon(
    _MarkerIconKey key, {
    required Color accent,
    required BusTrackerTheme tokens,
  }) {
    final existing = _sharedMarkerIcons[key];
    if (existing != null) {
      return Future<BitmapDescriptor?>.value(existing);
    }
    return _inFlightMarkerIcons.putIfAbsent(key, () async {
      try {
        final bytes = await _renderSequenceBadgePng(
          sequence: key.sequence,
          selected: key.selected,
          accent: accent,
          tokens: tokens,
          pixelRatio: key.pixelRatio,
        );
        if (bytes == null) return null;
        final descriptor = BitmapDescriptor.bytes(
          bytes,
          imagePixelRatio: key.pixelRatio,
        );
        if (_sharedMarkerIcons.length >= 400) {
          _sharedMarkerIcons.clear();
        }
        _sharedMarkerIcons[key] = descriptor;
        return descriptor;
      } finally {
        unawaited(_inFlightMarkerIcons.remove(key));
      }
    });
  }

  static Future<Uint8List?> _renderSequenceBadgePng({
    required int sequence,
    required bool selected,
    required Color accent,
    required BusTrackerTheme tokens,
    required double pixelRatio,
  }) async {
    final label = '$sequence';
    final double logicalHeight = selected ? 36 : 26;
    final double logicalWidth = label.length >= 3
        ? logicalHeight + 8
        : logicalHeight;
    final widthPx = math.max(1, (logicalWidth * pixelRatio).round());
    final heightPx = math.max(1, (logicalHeight * pixelRatio).round());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelRatio);

    final rect = Rect.fromLTWH(1.5, 1.5, logicalWidth - 3, logicalHeight - 3);
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(logicalHeight / 2),
    );

    final fillPaint = Paint()
      ..color = selected ? accent : tokens.cardSurface
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, fillPaint);

    final strokePaint = Paint()
      ..color = selected ? tokens.onOperatorAccent : accent
      ..strokeWidth = selected ? 2.5 : 1.75
      ..style = PaintingStyle.stroke;
    canvas.drawRRect(rrect, strokePaint);

    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: selected ? tokens.onOperatorAccent : tokens.textPrimary,
          fontSize: selected ? 14 : 11.5,
          fontWeight: FontWeight.w800,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout();

    textPainter.paint(
      canvas,
      Offset(
        (logicalWidth - textPainter.width) / 2,
        (logicalHeight - textPainter.height) / 2,
      ),
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(widthPx, heightPx);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return byteData?.buffer.asUint8List();
  }

  // --- Build ---

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isLwb = _isLwbRoute;
    final operatorAccent = isLwb ? tokens.lwbAccent : tokens.kmbAccent;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);

    final selectedPoint = _latLngForStop(_selectedStop);
    final selectedIndex = math.max(
      0,
      widget.stops.indexWhere((s) => s.key == _selectedStop.key),
    );

    final markersKey = (
      selectedKey: _selectedStop.key,
      isDark: isDark,
      isLwb: isLwb,
      pixelRatio: pixelRatio,
      iconVersion: _markerIconVersion,
    );
    if (_cachedMarkers == null || _cachedMarkersKey != markersKey) {
      final builtMarkers = <Marker>{};
      for (final item in _validStopPoints) {
        final isSelected = item.stop.key == _selectedStop.key;
        final iconKey = (
          sequence: item.stop.sequence,
          selected: isSelected,
          isDark: isDark,
          isLwb: isLwb,
          pixelRatio: pixelRatio,
        );
        final customIcon = _sharedMarkerIcons[iconKey];
        builtMarkers.add(
          Marker(
            markerId: MarkerId(item.stop.key),
            position: item.point,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: isSelected ? 2 : 1,
            consumeTapEvents: true,
            icon:
                customIcon ??
                BitmapDescriptor.defaultMarkerWithHue(
                  isSelected
                      ? (isLwb
                            ? BitmapDescriptor.hueOrange
                            : BitmapDescriptor.hueRed)
                      : BitmapDescriptor.hueAzure,
                ),
            onTap: () => _selectStop(item.stop),
          ),
        );
      }
      _cachedMarkers = builtMarkers;
      _cachedMarkersKey = markersKey;
    }
    final markers = _cachedMarkers!;

    final polylinesKey = (isDark: isDark, isLwb: isLwb);
    if (_cachedPolylines == null || _cachedPolylinesKey != polylinesKey) {
      final builtPolylines = <Polyline>{};
      if (_validStopPoints.length >= 2) {
        builtPolylines.add(
          Polyline(
            polylineId: const PolylineId('route_line'),
            points: _validStopPoints
                .map((e) => e.point)
                .toList(growable: false),
            color: operatorAccent.withValues(alpha: 0.72),
            width: 4,
            jointType: JointType.round,
          ),
        );
      }
      _cachedPolylines = builtPolylines;
      _cachedPolylinesKey = polylinesKey;
    }
    final polylines = _cachedPolylines!;

    final initialTarget =
        selectedPoint ??
        (_validStopPoints.isNotEmpty
            ? _validStopPoints.first.point
            : _hongKongFallbackCenter);

    final Widget body;
    if (_validStopPoints.isEmpty) {
      body = DataError(
        message: '目前離線快取未包含巴士站地圖座標，請連線後重新整理。',
        onRetry: () => unawaited(Navigator.of(context).maybePop()),
      );
    } else {
      body = LayoutBuilder(
        builder: (context, constraints) {
          final safePadding = MediaQuery.paddingOf(context);
          final textScale = MediaQuery.textScalerOf(context)
              .scale(1.0)
              .clamp(1.0, 1.35);
          final isSideBySide =
              constraints.maxWidth >= 560 &&
              constraints.maxWidth > constraints.maxHeight;

          final usableWidth = math.max(
            0.0,
            constraints.maxWidth - safePadding.left - safePadding.right,
          );
          final double sidebarWidth = isSideBySide
              ? math.min(
                      (usableWidth * 0.40).clamp(260.0, 360.0),
                      usableWidth * 0.46,
                    ) +
                    safePadding.left
              : 0.0;

          final double landscapeExtent = 78.0 * textScale;
          _landscapeItemExtent = landscapeExtent;

          if (_lastIsSideBySide != isSideBySide) {
            _lastIsSideBySide = isSideBySide;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              if (isSideBySide) {
                _syncLandscapeListToStop(_selectedStop, animate: false);
              } else {
                _syncWheelToStop(_selectedStop, animate: false);
              }
            });
          }

          final double portraitItemExtent = 80.0 * textScale;
          final double portraitWheelHeight = math
              .min(constraints.maxHeight * 0.36, portraitItemExtent * 2.35)
              .clamp(portraitItemExtent * 1.9, portraitItemExtent * 2.35);

          final EdgeInsets mapPadding;
          if (isSideBySide) {
            mapPadding = EdgeInsets.fromLTRB(
              sidebarWidth + 12,
              12,
              safePadding.right + 12,
              safePadding.bottom + 12,
            );
          } else {
            final restingBottomInset = math.min(
              safePadding.bottom +
                  4 +
                  (portraitWheelHeight + portraitItemExtent) / 2 +
                  12,
              constraints.maxHeight * 0.45,
            );
            mapPadding = EdgeInsets.fromLTRB(12, 12, 12, restingBottomInset);
          }

          final headerRow = Padding(
            padding: EdgeInsets.symmetric(horizontal: isSideBySide ? 10 : 12),
            child: Row(
              children: [
                Flexible(
                  child: Material(
                    color: tokens.cardSurface,
                    elevation: 0,
                    shape: StadiumBorder(
                      side: BorderSide(color: tokens.cardBorder),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isSideBySide
                                ? Icons.format_list_numbered
                                : Icons.unfold_more,
                            size: 15,
                            color: tokens.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '第 ${selectedIndex + 1} / ${widget.stops.length} 站',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _MapStepChip(
                  icon: Icons.place_outlined,
                  label: '回到所選站點',
                  enabled: selectedPoint != null,
                  onTap: selectedPoint != null ? _recenterOnSelectedStop : null,
                ),
              ],
            ),
          );

          return Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: GoogleMap(
                    initialCameraPosition: CameraPosition(
                      target: initialTarget,
                      zoom: _defaultStopZoom,
                    ),
                    style: isDark ? _darkMapStyleJson : null,
                    markers: markers,
                    polylines: polylines,
                    padding: mapPadding,
                    myLocationEnabled: _isMyLocationEnabled,
                    myLocationButtonEnabled: false,
                    trafficEnabled: false,
                    indoorViewEnabled: false,
                    buildingsEnabled: true,
                    scrollGesturesEnabled: true,
                    zoomGesturesEnabled: true,
                    rotateGesturesEnabled: true,
                    tiltGesturesEnabled: true,
                    mapToolbarEnabled: false,
                    zoomControlsEnabled: false,
                    compassEnabled: true,
                    onMapCreated: _onMapCreated,
                    onCameraMoveStarted: () {
                      _isCameraMoving = true;
                      if (_expectingProgrammaticMoveStart) {
                        _expectingProgrammaticMoveStart = false;
                        _programmaticMoveGuardTimer?.cancel();
                        return;
                      }
                      if (_trackingMode == MapTrackingMode.following) {
                        setState(() => _trackingMode = MapTrackingMode.freePan);
                      }
                    },
                    onCameraIdle: _onCameraIdle,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: RepaintBoundary(
                  child: EtaSoundWaveBar(active: _etaLoading),
                ),
              ),
              Positioned(
                top: 12,
                left: isSideBySide ? sidebarWidth + 12 : 12,
                right: isSideBySide ? safePadding.right + 12 : 12,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  left: !isSideBySide,
                  right: !isSideBySide,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 540),
                      child: RepaintBoundary(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (selectedPoint == null)
                              const DataNotice(
                                message: '此站點暫無座標資料，地圖僅顯示路線其他站點。',
                              ),
                            if (selectedPoint == null)
                              const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: _TrackingControlsPill(
                                mode: _trackingMode,
                                accent: operatorAccent,
                                onEnableTracking: () =>
                                    unawaited(_enableTracking()),
                                onStopTracking: () {
                                  AppHaptics.editToggle();
                                  _stopTracking();
                                },
                                onRecenterUser: _recenterFollowingUser,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (isSideBySide)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: sidebarWidth,
                  child: SafeArea(
                    top: false,
                    right: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(0, 8, 0, 6),
                          child: headerRow,
                        ),
                        Expanded(
                          child: ListView.builder(
                            controller: _landscapeListController,
                            itemCount: widget.stops.length,
                            itemExtent: landscapeExtent,
                            padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                            itemBuilder: (context, index) {
                              final stop = widget.stops[index];
                              final isSelected = stop.key == _selectedStop.key;
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 3,
                                ),
                                child: _buildStopCard(
                                  context: context,
                                  tokens: tokens,
                                  accent: operatorAccent,
                                  stop: stop,
                                  highlighted: isSelected,
                                  elevated: true,
                                  showActions: isSelected,
                                  onTap: () => _selectStop(stop),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: safePadding.bottom + 4,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 540),
                      child: RepaintBoundary(
                        child: _StopCardWheel(
                          key: _wheelKey,
                          controller: _wheelController,
                          stops: widget.stops,
                          selectedIndex: selectedIndex,
                          itemExtent: portraitItemExtent,
                          wheelHeight: portraitWheelHeight,
                          accent: operatorAccent,
                          bottomBar: headerRow,
                          onSelectedItemChanged: _onWheelItemChanged,
                          onScrollEnd: _onWheelScrollEnd,
                          onTapNeighbor: (index) =>
                              _selectStop(widget.stops[index]),
                          buildCard: (index, isCentered) {
                            final stop = widget.stops[index];
                            final stopHasLocation =
                                _latLngForStop(stop) != null;
                            return _buildStopCard(
                              context: context,
                              tokens: tokens,
                              accent: operatorAccent,
                              stop: stop,
                              highlighted: isCentered,
                              elevated: true,
                              showActions: isCentered,
                              onTap: isCentered && stopHasLocation
                                  ? _recenterOnSelectedStop
                                  : null,
                            );
                          },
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

    final windowHeight = MediaQuery.sizeOf(context).height;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: windowHeight < 500 ? 44.0 : null,
        title: Text(
          '${widget.route.number} 往 ${widget.route.destination}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_validStopPoints.isNotEmpty)
            if (_showingWholeRoute && selectedPoint != null)
              TextButton.icon(
                onPressed: _recenterOnSelectedStop,
                icon: const Icon(Icons.center_focus_strong_outlined, size: 18),
                label: const Text('回到站點'),
              )
            else
              TextButton.icon(
                onPressed: _fitAllRouteStops,
                icon: const Icon(Icons.fit_screen_outlined, size: 18),
                label: const Text('顯示整條路線'),
              ),
        ],
      ),
      body: body,
    );
  }

  Widget _buildStopCard({
    required BuildContext context,
    required BusTrackerTheme tokens,
    required Color accent,
    required RouteStop stop,
    required bool highlighted,
    required bool elevated,
    required bool showActions,
    VoidCallback? onTap,
  }) {
    final parsed = _parsedStopInfo(stop);
    final arrivalsBySeq = _arrivalsBySeq;
    final arrivals = arrivalsBySeq == null
        ? null
        : (arrivalsBySeq[stop.sequence] ?? const <BusArrival>[]);

    return _CompactMapStopCard(
      key: ValueKey(
        showActions ? 'map-eta-${stop.key}' : 'map-wheel-${stop.key}',
      ),
      route: widget.route,
      stop: stop,
      stopDisplayName: parsed.name,
      stopCode: parsed.code,
      arrivals: arrivals,
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      now: widget.service.now,
      error: _etaError,
      loading: _etaLoading,
      clockListenable: _clockTick,
      accent: accent,
      highlighted: highlighted,
      elevated: elevated,
      showActions: showActions,
      homeStore: widget.homeStore,
      liveActivityController: showActions
          ? widget.liveActivityController
          : null,
      onTogglePin: () => unawaited(_togglePinStop(stop, parsed.name)),
      onTap: onTap,
    );
  }
}

class _CompactMapStopCard extends StatelessWidget {
  const _CompactMapStopCard({
    super.key,
    required this.route,
    required this.stop,
    required this.stopDisplayName,
    required this.stopCode,
    required this.arrivals,
    required this.updatedAt,
    required this.lastAttemptAt,
    required this.now,
    required this.error,
    required this.loading,
    required this.clockListenable,
    required this.accent,
    required this.highlighted,
    required this.elevated,
    required this.showActions,
    required this.homeStore,
    required this.liveActivityController,
    required this.onTogglePin,
    this.onTap,
  });

  final BusRoute route;
  final RouteStop stop;
  final String stopDisplayName;
  final String? stopCode;
  final List<BusArrival>? arrivals;
  final DateTime? updatedAt;
  final DateTime? lastAttemptAt;
  final DateTime Function() now;
  final String? error;
  final bool loading;
  final Listenable clockListenable;
  final Color accent;
  final bool highlighted;
  final bool elevated;
  final bool showActions;
  final HomeStore homeStore;
  final LiveActivityController? liveActivityController;
  final VoidCallback onTogglePin;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasSecondary = hasSecondaryArrivalText(arrivals);
    final bgColor = highlighted
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.14 : 0.06),
            tokens.cardSurface,
          )
        : tokens.cardSurface;
    final borderSide = highlighted
        ? BorderSide(color: accent, width: 1.5)
        : BorderSide(color: tokens.cardBorder);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.fromBorderSide(borderSide),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: highlighted ? 6 : 4,
                  child: ColoredBox(color: accent),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(13, 8, showActions ? 6 : 12, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    '${stop.sequence}. $stopDisplayName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                if (stopCode case final String code) ...[
                                  const SizedBox(width: 5),
                                  StopCodeBadge(code: code),
                                ],
                              ],
                            ),
                            if (hasSecondary) ...[
                              const SizedBox(height: 2),
                              _CompactSecondaryEtaLine(
                                identityKey: stop.key,
                                arrivals: arrivals,
                                now: now,
                                clockListenable: clockListenable,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      EtaFreshnessPill(
                        identityKey: stop.key,
                        arrivals: arrivals,
                        updatedAt: updatedAt,
                        lastAttemptAt: lastAttemptAt,
                        now: now,
                        error: error,
                        loading: loading,
                        clockListenable: clockListenable,
                        primaryFontSize: 16,
                        fallbackFontSize: 13.5,
                      ),
                      if (showActions) ...[
                        if (liveActivityController
                            case final LiveActivityController controller)
                          LiveActivityToggleButton(
                            controller: controller,
                            route: route,
                            stop: stop,
                            stopDisplayName: stopDisplayName,
                            stopCode: stopCode,
                            arrivals: arrivals,
                            updatedAt: updatedAt,
                            accent: accent,
                            size: 30,
                          ),
                        ListenableBuilder(
                          listenable: homeStore,
                          builder: (context, _) {
                            final loaded = homeStore.loaded;
                            final pinned =
                                loaded && homeStore.isStopPinned(stop);
                            return IconButton(
                              tooltip: pinned ? '取消置頂站點' : '置頂站點到主頁',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              icon: Icon(
                                pinned
                                    ? Icons.push_pin
                                    : Icons.push_pin_outlined,
                                size: 18,
                                color: !loaded
                                    ? null
                                    : (pinned
                                          ? tokens.kmbAccent
                                          : tokens.textSecondary),
                              ),
                              onPressed: loaded ? onTogglePin : null,
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactSecondaryEtaLine extends StatelessWidget {
  const _CompactSecondaryEtaLine({
    required this.identityKey,
    required this.arrivals,
    required this.now,
    required this.clockListenable,
  });

  final String identityKey;
  final List<BusArrival>? arrivals;
  final DateTime Function() now;
  final Listenable clockListenable;

  @override
  Widget build(BuildContext context) {
    Widget buildText() {
      final theme = Theme.of(context);
      final tokens = BusTrackerTheme.of(context);
      final secondaryStyle = theme.textTheme.bodySmall?.copyWith(
        fontSize: 11.5,
        color: tokens.textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      final data = secondaryArrivalData(arrivals, now());
      if (data.remark.isEmpty && data.subsequentMinutes.isEmpty) {
        return const SizedBox.shrink();
      }
      final spans = <InlineSpan>[];
      if (data.remark.isNotEmpty) {
        spans.add(TextSpan(text: data.remark));
      }
      if (data.subsequentMinutes.isNotEmpty) {
        if (data.remark.isNotEmpty) {
          spans.add(const TextSpan(text: ' · '));
        }
        spans.add(const TextSpan(text: '之後：'));
        for (var i = 0; i < data.subsequentMinutes.length; i++) {
          if (i > 0) {
            spans.add(const TextSpan(text: '、'));
          }
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: AnimatedEtaMinutes(
                key: ValueKey('map-eta-secondary-$identityKey-$i'),
                minutes: data.subsequentMinutes[i],
                style: secondaryStyle,
                animateSize: true,
              ),
            ),
          );
        }
        spans.add(const TextSpan(text: ' 分鐘'));
      }
      return Text.rich(
        TextSpan(children: spans),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: secondaryStyle,
      );
    }

    if (hasMultipleTimedArrivals(arrivals)) {
      return ListenableBuilder(
        listenable: clockListenable,
        builder: (context, _) => buildText(),
      );
    }
    return buildText();
  }
}

class _StopCardWheel extends StatefulWidget {
  const _StopCardWheel({
    super.key,
    required this.controller,
    required this.stops,
    required this.selectedIndex,
    required this.itemExtent,
    required this.wheelHeight,
    required this.accent,
    required this.bottomBar,
    required this.onSelectedItemChanged,
    required this.onScrollEnd,
    required this.onTapNeighbor,
    required this.buildCard,
  });

  final FixedExtentScrollController controller;
  final List<RouteStop> stops;
  final int selectedIndex;
  final double itemExtent;
  final double wheelHeight;
  final Color accent;
  final Widget bottomBar;
  final ValueChanged<int> onSelectedItemChanged;
  final VoidCallback onScrollEnd;
  final ValueChanged<int> onTapNeighbor;
  final Widget Function(int index, bool isCentered) buildCard;

  @override
  State<_StopCardWheel> createState() => _StopCardWheelState();
}

class _StopCardWheelState extends State<_StopCardWheel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _revealController;
  Timer? _fadeOutHoldTimer;
  bool _neighborsRevealed = false;
  bool _suppressRevealNotifications = false;

  @override
  void initState() {
    super.initState();
    _revealController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
          reverseDuration: const Duration(milliseconds: 360),
        )..addStatusListener((status) {
          if (!mounted) return;
          if (status == AnimationStatus.dismissed && _neighborsRevealed) {
            setState(() => _neighborsRevealed = false);
          } else if (status != AnimationStatus.dismissed &&
              !_neighborsRevealed) {
            setState(() => _neighborsRevealed = true);
          }
        });
  }

  @override
  void didUpdateWidget(_StopCardWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.itemExtent - widget.itemExtent).abs() > 0.5) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.controller.hasClients) return;
        _suppressRevealNotifications = true;
        try {
          widget.controller.jumpToItem(widget.selectedIndex);
        } finally {
          _suppressRevealNotifications = false;
        }
      });
    }
  }

  @override
  void dispose() {
    _fadeOutHoldTimer?.cancel();
    _fadeOutHoldTimer = null;
    _revealController.dispose();
    super.dispose();
  }

  void _showNeighbors() {
    _fadeOutHoldTimer?.cancel();
    _fadeOutHoldTimer = null;
    if (!_neighborsRevealed) {
      setState(() => _neighborsRevealed = true);
    }
    if (_revealController.status != AnimationStatus.completed &&
        _revealController.status != AnimationStatus.forward) {
      unawaited(_revealController.forward());
    }
  }

  void _scheduleHideNeighbors() {
    _fadeOutHoldTimer?.cancel();
    _fadeOutHoldTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      unawaited(_revealController.reverse());
    });
  }

  double _currentWheelItem() {
    final controller = widget.controller;
    if (!controller.hasClients ||
        !controller.position.hasContentDimensions ||
        widget.itemExtent <= 0) {
      return widget.selectedIndex.toDouble();
    }
    return controller.offset / widget.itemExtent;
  }

  @override
  Widget build(BuildContext context) {
    final stops = widget.stops;
    final shellHeight = math.max(0.0, widget.itemExtent - 10.0);

    return SizedBox(
      height: widget.wheelHeight,
      child: _VerticalCenterHitBox(
        activeBandHeight: _neighborsRevealed ? null : widget.itemExtent + 14.0,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: AnimatedBuilder(
                    animation: _revealController,
                    builder: (context, _) {
                      final reveal = Curves.easeOutCubic.transform(
                        _revealController.value,
                      );
                      final restOpacity = 1.0 - reveal;
                      if (restOpacity <= 0.01) {
                        return const SizedBox.shrink();
                      }
                      final idx = widget.selectedIndex;
                      return Center(
                        child: SizedBox(
                          height: shellHeight,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                if (stops.length > 2)
                                  _RestingStackLayer(
                                    offsetY: -13,
                                    scale: 0.90,
                                    opacity: restOpacity * 0.55,
                                    child: _CardStackShell(
                                      height: shellHeight,
                                      accent: widget.accent,
                                    ),
                                  ),
                                if (stops.length > 1)
                                  _RestingStackLayer(
                                    offsetY: -7,
                                    scale: 0.95,
                                    opacity: restOpacity * 0.85,
                                    child: _CardStackShell(
                                      height: shellHeight,
                                      accent: widget.accent,
                                    ),
                                  ),
                                if (idx < stops.length - 1)
                                  _RestingStackLayer(
                                    offsetY: 5,
                                    scale: 0.96,
                                    opacity: restOpacity * 0.65,
                                    child: _CardStackShell(
                                      height: shellHeight,
                                      accent: widget.accent,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (_suppressRevealNotifications || notification.depth != 0) {
                  return false;
                }
                if (notification is ScrollStartNotification) {
                  _showNeighbors();
                } else if (notification is ScrollUpdateNotification) {
                  _fadeOutHoldTimer?.cancel();
                  _fadeOutHoldTimer = null;
                } else if (notification is ScrollEndNotification) {
                  widget.onScrollEnd();
                  _scheduleHideNeighbors();
                }
                return false;
              },
              child: ListWheelScrollView.useDelegate(
                controller: widget.controller,
                physics: const FixedExtentScrollPhysics(),
                itemExtent: widget.itemExtent,
                diameterRatio: 2.1,
                perspective: 0.003,
                squeeze: 0.98,
                overAndUnderCenterOpacity: 1.0,
                clipBehavior: Clip.none,
                onSelectedItemChanged: widget.onSelectedItemChanged,
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: stops.length,
                  builder: (context, index) {
                    return AnimatedBuilder(
                      animation: Listenable.merge([
                        widget.controller,
                        _revealController,
                      ]),
                      builder: (context, _) {
                        final currentPos = _currentWheelItem();
                        final distance = (index - currentPos).abs();
                        final reveal = Curves.easeOutCubic.transform(
                          _revealController.value,
                        );
                        final targetNeighborOpacity = distance <= 1.0
                            ? ui.lerpDouble(1.0, 0.78, distance)!
                            : (distance <= 2.2
                                  ? ui.lerpDouble(
                                      0.78,
                                      0.0,
                                      (distance - 1.0) / 1.2,
                                    )!
                                  : 0.0);
                        final restingOpacity = (1.0 - distance * 2.5).clamp(
                          0.0,
                          1.0,
                        );
                        final opacity = ui
                            .lerpDouble(
                              restingOpacity,
                              targetNeighborOpacity,
                              reveal,
                            )!
                            .clamp(0.0, 1.0);
                        if (opacity <= 0.01) {
                          return const SizedBox.shrink();
                        }

                        final scale = ui.lerpDouble(
                          1.0,
                          0.94,
                          distance.clamp(0.0, 1.0),
                        )!;
                        final isCentered = distance < 0.35;
                        final cardWidget = widget.buildCard(index, isCentered);
                        final wrappedCard = isCentered
                            ? cardWidget
                            : GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: reveal > 0.25
                                    ? () => widget.onTapNeighbor(index)
                                    : null,
                                child: IgnorePointer(child: cardWidget),
                              );

                        return Opacity(
                          opacity: opacity,
                          child: Transform.scale(
                            scale: scale,
                            alignment: Alignment.center,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 3,
                              ),
                              child: Align(
                                alignment: Alignment.center,
                                child: SingleChildScrollView(
                                  physics: const NeverScrollableScrollPhysics(),
                                  child: wrappedCard,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 2,
              child: AnimatedBuilder(
                animation: _revealController,
                builder: (context, child) {
                  final reveal = Curves.easeOutCubic.transform(
                    _revealController.value,
                  );
                  final opacity = (1.0 - reveal).clamp(0.0, 1.0);
                  if (opacity <= 0.01) {
                    return const SizedBox.shrink();
                  }
                  return IgnorePointer(
                    ignoring: reveal > 0.25,
                    child: Opacity(opacity: opacity, child: child),
                  );
                },
                child: widget.bottomBar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RestingStackLayer extends StatelessWidget {
  const _RestingStackLayer({
    required this.offsetY,
    required this.scale,
    required this.opacity,
    required this.child,
  });

  final double offsetY;
  final double scale;
  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, offsetY),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }
}

class _VerticalCenterHitBox extends SingleChildRenderObjectWidget {
  const _VerticalCenterHitBox({
    required this.activeBandHeight,
    required super.child,
  });

  final double? activeBandHeight;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderVerticalCenterHitBox(activeBandHeight);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVerticalCenterHitBox renderObject,
  ) {
    renderObject.activeBandHeight = activeBandHeight;
  }
}

class _RenderVerticalCenterHitBox extends RenderProxyBox {
  _RenderVerticalCenterHitBox(this._activeBandHeight);

  double? _activeBandHeight;

  set activeBandHeight(double? value) {
    if (_activeBandHeight == value) return;
    _activeBandHeight = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final band = _activeBandHeight;
    if (band != null && position.dy < (size.height - band) / 2) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

class _CardStackShell extends StatelessWidget {
  const _CardStackShell({required this.height, required this.accent});

  final double height;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          accent.withValues(alpha: isDark ? 0.14 : 0.06),
          tokens.cardSurface,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

class _TrackingControlsPill extends StatelessWidget {
  const _TrackingControlsPill({
    required this.mode,
    required this.accent,
    required this.onEnableTracking,
    required this.onStopTracking,
    required this.onRecenterUser,
  });

  final MapTrackingMode mode;
  final Color accent;
  final VoidCallback onEnableTracking;
  final VoidCallback onStopTracking;
  final VoidCallback onRecenterUser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (mode == MapTrackingMode.freePan) {
      return Material(
        color: tokens.cardSurface,
        elevation: 0,
        shape: StadiumBorder(side: BorderSide(color: tokens.cardBorder)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: onRecenterUser,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.near_me_outlined,
                      size: 18,
                      color: tokens.locationAccent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '回到目前位置',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(width: 1, height: 20, color: tokens.cardBorder),
            Tooltip(
              message: '關閉定位追蹤',
              child: InkWell(
                onTap: onStopTracking,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  child: Icon(
                    Icons.close,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final isFollowing = mode == MapTrackingMode.following;
    final isRequesting = mode == MapTrackingMode.requesting;
    final bgColor = isFollowing
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.24 : 0.12),
            tokens.cardSurface,
          )
        : tokens.cardSurface;
    final borderColor = isFollowing ? accent : tokens.cardBorder;
    final fgColor = isFollowing ? accent : tokens.textPrimary;

    final Widget iconWidget = isRequesting
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: tokens.textSecondary,
            ),
          )
        : Icon(
            isFollowing ? Icons.my_location : Icons.location_searching,
            size: 18,
            color: fgColor,
          );

    final label = switch (mode) {
      MapTrackingMode.off => '定位追蹤',
      MapTrackingMode.requesting => '定位中…',
      MapTrackingMode.following => '追蹤中',
      MapTrackingMode.freePan => '回到目前位置',
    };

    final tooltip = switch (mode) {
      MapTrackingMode.off => '開啟定位追蹤',
      MapTrackingMode.requesting => '正在取得目前位置',
      MapTrackingMode.following => '關閉定位追蹤',
      MapTrackingMode.freePan => '回到目前位置',
    };

    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        elevation: 0,
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: isRequesting
              ? null
              : (isFollowing ? onStopTracking : onEnableTracking),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconWidget,
                const SizedBox(width: 6),
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: fgColor,
                    fontWeight: isFollowing ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapStepChip extends StatelessWidget {
  const _MapStepChip({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final color = enabled
        ? tokens.textPrimary
        : tokens.textSecondary.withValues(alpha: 0.45);

    return Material(
      color: tokens.cardSurface,
      elevation: 0,
      shape: StadiumBorder(side: BorderSide(color: tokens.cardBorder)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 3),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
