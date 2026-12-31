import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'bus_service.dart';
import 'models.dart';
import 'widgets/eta_freshness.dart';

/// Outcome of toggling a bus stop in the iOS Live Activity.
enum LiveActivityToggleResult {
  added,
  removed,
  limitReached,
  disabledInSettings,
  failed,
}

enum _NativeSyncStatus { ok, disabled, failed }

({String company, List<int> etaTimestampsMs, String remark}) _extractEtaFields(
  List<BusArrival> arrivals,
) {
  final company = arrivals.any((arrival) => arrival.company == 'LWB')
      ? 'LWB'
      : 'KMB';
  final timestamps = <int>[
    for (final arrival in arrivals)
      if (arrival.eta case final DateTime eta) eta.millisecondsSinceEpoch,
  ]..sort();
  BusArrival? primary;
  for (final arrival in arrivals) {
    if (arrival.eta != null) {
      primary = arrival;
      break;
    }
  }
  primary ??= arrivals.isNotEmpty ? arrivals.first : null;
  return (
    company: company,
    etaTimestampsMs: timestamps.take(3).toList(growable: false),
    remark: primary?.remark ?? '',
  );
}

RouteStop? _parseOpenStopPayload(Object? raw) {
  if (raw is! Map<Object?, Object?>) return null;
  final routeNumber = raw['routeNumber'];
  final directionCode = raw['directionCode'];
  final serviceTypeRaw = raw['serviceType'];
  final sequenceRaw = raw['sequence'];
  final stopId = raw['stopId'];
  if (routeNumber is! String ||
      !routeNumberPattern.hasMatch(routeNumber) ||
      directionCode is! String ||
      serviceTypeRaw is! num ||
      serviceTypeRaw != serviceTypeRaw.toInt() ||
      sequenceRaw is! num ||
      sequenceRaw != sequenceRaw.toInt() ||
      stopId is! String ||
      !stopIdPattern.hasMatch(stopId)) {
    return null;
  }
  final BusDirection direction;
  try {
    direction = BusDirection.fromJson(directionCode);
  } on FormatException {
    return null;
  }
  final serviceType = serviceTypeRaw.toInt();
  final sequence = sequenceRaw.toInt();
  if (serviceType <= 0 || sequence <= 0) return null;
  return RouteStop(
    number: routeNumber,
    direction: direction,
    serviceType: serviceType,
    sequence: sequence,
    stopId: stopId,
  );
}

class _TrackedLiveStop {
  _TrackedLiveStop({
    required this.stop,
    required this.destination,
    required this.stopName,
    required this.stopCode,
    required this.company,
    required this.etaTimestampsMs,
    required this.remark,
    required this.hasError,
    required this.updatedAt,
    DateTime? lastAttemptAt,
    this.lastSyncedStage,
  }) : lastAttemptAt = lastAttemptAt ?? updatedAt;

  final RouteStop stop;
  final String destination;
  final String stopName;
  final String? stopCode;
  String company;
  List<int> etaTimestampsMs;
  String remark;
  bool hasError;
  DateTime? updatedAt;
  DateTime? lastAttemptAt;
  bool loading = false;
  EtaFreshnessStage? lastSyncedStage;

  String get key => stop.key;

  EtaFreshnessState evaluateFreshness(DateTime now) {
    return EtaFreshnessState.evaluate(
      now: now,
      updatedAt: updatedAt,
      lastAttemptAt: lastAttemptAt,
      loading: loading,
      hasError: hasError,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    'key': key,
    'routeNumber': stop.number,
    'directionCode': stop.direction.code,
    'serviceType': stop.serviceType,
    'sequence': stop.sequence,
    'stopId': stop.stopId,
    'destination': destination,
    'stopName': stopName,
    'stopCode': stopCode,
    'company': company,
    'etaTimestampsMs': etaTimestampsMs,
    'remark': remark,
    'hasError': hasError,
    'updatedAtMs': updatedAt?.millisecondsSinceEpoch,
    'freshnessStage': lastSyncedStage?.name,
    'isLoading': loading,
  };

  static _TrackedLiveStop? tryFromNativeMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final routeNumber = raw['routeNumber'];
    final directionCode = raw['directionCode'];
    final serviceTypeRaw = raw['serviceType'];
    final sequenceRaw = raw['sequence'];
    final stopId = raw['stopId'];
    final destination = raw['destination'];
    final stopName = raw['stopName'];
    if (routeNumber is! String ||
        routeNumber.isEmpty ||
        directionCode is! String ||
        (directionCode != 'O' && directionCode != 'I') ||
        serviceTypeRaw is! num ||
        sequenceRaw is! num ||
        stopId is! String ||
        stopId.isEmpty ||
        destination is! String ||
        stopName is! String) {
      return null;
    }
    final serviceType = serviceTypeRaw.toInt();
    final sequence = sequenceRaw.toInt();
    if (serviceType <= 0 || sequence <= 0) return null;

    final rawStopCode = raw['stopCode'];
    final stopCode = rawStopCode is String && rawStopCode.isNotEmpty
        ? rawStopCode
        : null;
    final rawCompany = raw['company'];
    final company = rawCompany == 'LWB' ? 'LWB' : 'KMB';
    final rawTimestamps = raw['etaTimestampsMs'];
    final timestamps = <int>[
      if (rawTimestamps is List<Object?>)
        for (final item in rawTimestamps)
          if (item is num) item.toInt(),
    ]..sort();
    final rawRemark = raw['remark'];
    final remark = rawRemark is String ? rawRemark : '';
    final hasError = raw['hasError'] == true;
    final rawUpdatedAtMs = raw['updatedAtMs'];
    final DateTime? updatedAt =
        rawUpdatedAtMs is num && rawUpdatedAtMs == rawUpdatedAtMs.toInt()
        ? DateTime.fromMillisecondsSinceEpoch(rawUpdatedAtMs.toInt())
        : null;
    final rawFreshnessStage = raw['freshnessStage'];
    final EtaFreshnessStage? parsedStage = switch (rawFreshnessStage) {
      'pending' => EtaFreshnessStage.pending,
      'fresh' => EtaFreshnessStage.fresh,
      'warm' => EtaFreshnessStage.warm,
      'stale' => EtaFreshnessStage.stale,
      _ => null,
    };
    final restoredStage =
        parsedStage ??
        (hasError
            ? EtaFreshnessStage.stale
            : updatedAt == null
            ? EtaFreshnessStage.pending
            : EtaFreshnessStage.fresh);

    return _TrackedLiveStop(
      stop: RouteStop(
        number: routeNumber,
        direction: directionCode == 'O'
            ? BusDirection.outbound
            : BusDirection.inbound,
        serviceType: serviceType,
        sequence: sequence,
        stopId: stopId,
      ),
      destination: destination,
      stopName: stopName,
      stopCode: stopCode,
      company: company,
      etaTimestampsMs: timestamps.take(3).toList(growable: false),
      remark: remark,
      hasError: hasError,
      updatedAt: updatedAt,
      lastAttemptAt: updatedAt,
      lastSyncedStage: restoredStage,
    );
  }
}

/// Manages the iOS Live Activity (Dynamic Island / Lock Screen) tracking up to
/// [maxStops] bus stops simultaneously via the `plan0/live_activity` channel.
class LiveActivityController extends ChangeNotifier
    with WidgetsBindingObserver {
  LiveActivityController({required this._service, MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'plan0/live_activity';
  static const int maxStops = 4;
  static const Duration _syncDebounce = Duration(milliseconds: 250);

  static bool get _isIosPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool _isActiveLifecycle(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  final BusService _service;
  final MethodChannel _channel;

  final List<_TrackedLiveStop> _trackedStops = <_TrackedLiveStop>[];
  bool _isSupported = false;
  bool _initialized = false;
  bool _disposed = false;
  bool _observerRegistered = false;
  bool _foreground = true;
  Timer? _freshnessTimer;
  Timer? _debounceTimer;
  Future<void> _operationChain = Future<void>.value();
  int _syncInFlightCount = 0;
  int _fetchGeneration = 0;
  DateTime? _lastSyncCompletedAt;
  bool _reconcileAfterSync = false;
  RouteStop? _pendingOpenStop;

  /// Whether iOS Live Activities are supported on the current device (iOS 16.2+).
  bool get isSupported => _isSupported;

  /// Number of bus stops currently tracked in the Live Activity (0 to [maxStops]).
  int get activeCount => _trackedStops.length;

  /// Deep-linked stop waiting to be opened by the UI, if any.
  RouteStop? get pendingOpenStop => _pendingOpenStop;

  /// Consumes and returns any buffered deep-linked stop from a Live Activity tap.
  RouteStop? takePendingOpenStop() {
    final pending = _pendingOpenStop;
    _pendingOpenStop = null;
    return pending;
  }

  /// Whether [stop] is currently tracked in the Live Activity.
  bool isTracking(RouteStop stop) => isTrackingKey(stop.key);

  /// Whether [stopKey] is currently tracked in the Live Activity.
  bool isTrackingKey(String stopKey) {
    return _trackedStops.any((item) => item.key == stopKey);
  }

  /// Initializes native channel listeners and restores any active Live Activity.
  Future<void> init() async {
    if (_disposed || _initialized) return;
    _initialized = true;
    if (!_isIosPlatform) {
      _isSupported = false;
      return;
    }

    WidgetsBinding.instance.addObserver(this);
    _observerRegistered = true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = _isActiveLifecycle(lifecycle);

    _channel.setMethodCallHandler(_handleNativeCall);
    await _reconcileWithNative(checkFreshness: true);
    if (_disposed || !_isSupported) return;
    await _consumeNativePendingOpenStop();
  }

  /// Adds or removes [stop] from the iOS Live Activity.
  Future<LiveActivityToggleResult> toggleStop({
    required BusRoute route,
    required RouteStop stop,
    required String stopDisplayName,
    String? stopCode,
    List<BusArrival>? initialArrivals,
    DateTime? updatedAt,
  }) {
    if (_disposed || !_isSupported) {
      return Future<LiveActivityToggleResult>.value(
        LiveActivityToggleResult.failed,
      );
    }

    return _enqueue(() async {
      if (_disposed || !_isSupported) {
        return LiveActivityToggleResult.failed;
      }

      final existingIndex = _trackedStops.indexWhere(
        (item) => item.key == stop.key,
      );
      if (existingIndex >= 0) {
        final removed = _trackedStops.removeAt(existingIndex);
        _cancelDebounce();
        _syncFreshnessTimer();
        _notify();

        final status = await _syncToNative();
        if (_disposed) return LiveActivityToggleResult.removed;
        if (status != _NativeSyncStatus.ok && _trackedStops.isNotEmpty) {
          final insertAt = existingIndex.clamp(0, _trackedStops.length);
          _trackedStops.insert(insertAt, removed);
          _syncFreshnessTimer();
          _notify();
          return LiveActivityToggleResult.failed;
        }
        return LiveActivityToggleResult.removed;
      }

      if (_trackedStops.length >= maxStops) {
        return LiveActivityToggleResult.limitReached;
      }

      final parsed = BusStop.splitStopName(stopDisplayName);
      final cleanStopName = parsed.name;
      final cleanStopCode = (stopCode != null && stopCode.isNotEmpty)
          ? stopCode
          : parsed.code;
      final initialFields = initialArrivals != null
          ? _extractEtaFields(initialArrivals)
          : null;
      final snapshotUpdatedAt = initialArrivals != null ? updatedAt : null;

      final tracked = _TrackedLiveStop(
        stop: stop,
        destination: route.destination,
        stopName: cleanStopName,
        stopCode: cleanStopCode,
        company: initialFields?.company ?? 'KMB',
        etaTimestampsMs: initialFields?.etaTimestampsMs ?? const <int>[],
        remark: initialFields?.remark ?? '',
        hasError: false,
        updatedAt: snapshotUpdatedAt,
        lastAttemptAt: snapshotUpdatedAt,
      );

      _trackedStops.add(tracked);
      _cancelDebounce();
      _notify();

      final status = await _syncToNative();
      if (_disposed) return LiveActivityToggleResult.failed;

      if (status != _NativeSyncStatus.ok) {
        _trackedStops.removeWhere((item) => item.key == stop.key);
        _syncFreshnessTimer();
        _notify();
        return status == _NativeSyncStatus.disabled
            ? LiveActivityToggleResult.disabledInSettings
            : LiveActivityToggleResult.failed;
      }

      _syncFreshnessTimer();
      _onFreshnessTick();

      return LiveActivityToggleResult.added;
    });
  }

  /// Opportunistically feeds freshly fetched arrivals from visible UI screens
  /// into the Live Activity without triggering duplicate network fetches.
  void recordArrivals(
    RouteStop stop,
    List<BusArrival> arrivals,
    DateTime updatedAt,
  ) {
    if (_disposed || !_isSupported || _trackedStops.isEmpty) return;
    final index = _trackedStops.indexWhere((item) => item.key == stop.key);
    if (index < 0) return;

    final existing = _trackedStops[index];
    final previousUpdatedAt = existing.updatedAt;
    if (previousUpdatedAt != null && !updatedAt.isAfter(previousUpdatedAt)) {
      return;
    }

    final fields = _extractEtaFields(arrivals);
    existing
      ..company = fields.company
      ..etaTimestampsMs = fields.etaTimestampsMs
      ..remark = fields.remark
      ..hasError = false
      ..updatedAt = updatedAt
      ..lastAttemptAt = updatedAt;

    _scheduleDebouncedSync();
  }

  /// Ends all active Live Activities and clears tracked stops.
  Future<void> endAll() {
    if (_disposed || !_isSupported) return Future<void>.value();
    return _enqueue(() async {
      if (_disposed || !_isSupported) return;
      _trackedStops.clear();
      _cancelDebounce();
      _syncFreshnessTimer();
      _notify();
      try {
        await _channel.invokeMethod<void>('endAll');
      } on MissingPluginException {
        // Ignore on unsupported hosts/tests.
      } on PlatformException {
        // Ignore platform cleanup errors.
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = _isActiveLifecycle(state);
    final wasActive = _foreground;
    _foreground = active;
    if (!active) {
      _fetchGeneration++;
      for (final item in _trackedStops) {
        item.loading = false;
      }
      _stopFreshnessTimer();
      _cancelDebounce();
      return;
    }
    if (_disposed || !_isIosPlatform) return;
    if (!wasActive || state == AppLifecycleState.resumed) {
      unawaited(_reconcileWithNative(checkFreshness: true));
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _operationChain = _operationChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _consumeNativePendingOpenStop() async {
    if (_disposed || !_isIosPlatform) return;
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'consumePendingOpenStop',
      );
      if (_disposed) return;
      final stop = _parseOpenStopPayload(raw);
      if (stop != null) {
        _pendingOpenStop = stop;
        _notify();
      }
    } on MissingPluginException {
      // Ignore on unsupported hosts/tests.
    } on PlatformException {
      // Ignore platform channel errors.
    }
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onOpenStop') {
      final stop = _parseOpenStopPayload(call.arguments);
      if (stop != null) {
        _pendingOpenStop = stop;
        _notify();
      }
      return;
    }
    if (call.method != 'onStateChanged') return;
    final args = call.arguments;
    if (args is! Map<Object?, Object?>) return;
    final rawKeys = args['activeStopKeys'];
    if (rawKeys is! List<Object?>) return;

    final activeKeys = <String>{
      for (final item in rawKeys)
        if (item is String && item.isNotEmpty) item,
    };

    if (_syncInFlightCount > 0) {
      _reconcileAfterSync = true;
      return;
    }

    final currentKeys = <String>{for (final item in _trackedStops) item.key};
    if (setEquals(activeKeys, currentKeys)) return;

    final lastSync = _lastSyncCompletedAt;
    if (lastSync != null &&
        _service.now().difference(lastSync) <
            const Duration(milliseconds: 500)) {
      unawaited(_reconcileWithNative(checkFreshness: false));
      return;
    }

    final previousCount = _trackedStops.length;
    _trackedStops.removeWhere((item) => !activeKeys.contains(item.key));
    final hasUnknownActiveKey = activeKeys.any((key) => !isTrackingKey(key));

    if (_trackedStops.length != previousCount) {
      if (_trackedStops.isEmpty) {
        _cancelDebounce();
      }
      _syncFreshnessTimer();
      _notify();
    }

    if (hasUnknownActiveKey) {
      unawaited(_reconcileWithNative(checkFreshness: false));
    }
  }

  Future<void> _reconcileWithNative({required bool checkFreshness}) {
    return _enqueue(() async {
      if (_disposed || !_isIosPlatform) return;

      final Object? rawStatus;
      try {
        rawStatus = await _channel.invokeMethod<Object?>('getStatus');
      } on MissingPluginException {
        if (_isSupported || _trackedStops.isNotEmpty) {
          _isSupported = false;
          _trackedStops.clear();
          _stopFreshnessTimer();
          _notify();
        }
        return;
      } on PlatformException {
        if (_isSupported || _trackedStops.isNotEmpty) {
          _isSupported = false;
          _trackedStops.clear();
          _stopFreshnessTimer();
          _notify();
        }
        return;
      }

      if (_disposed) return;
      if (rawStatus is! Map<Object?, Object?>) return;

      final nextSupported = rawStatus['supported'] == true;
      final previousSupported = _isSupported;
      final previousKeys = [for (final item in _trackedStops) item.key];

      _isSupported = nextSupported;
      if (!nextSupported) {
        _trackedStops.clear();
      } else {
        final rawActiveKeys = rawStatus['activeStopKeys'];
        final activeKeys = <String>[
          if (rawActiveKeys is List<Object?>)
            for (final item in rawActiveKeys)
              if (item is String && item.isNotEmpty) item,
        ];

        final nativeStopsByKey = <String, _TrackedLiveStop>{};
        final rawStops = rawStatus['stops'];
        if (rawStops is List<Object?>) {
          for (final item in rawStops) {
            final parsed = _TrackedLiveStop.tryFromNativeMap(item);
            if (parsed != null) {
              nativeStopsByKey[parsed.key] = parsed;
            }
          }
        }

        final existingByKey = <String, _TrackedLiveStop>{
          for (final item in _trackedStops) item.key: item,
        };

        final orderedKeys = rawActiveKeys is List<Object?>
            ? activeKeys
            : nativeStopsByKey.keys.toList(growable: false);
        final reconciled = <_TrackedLiveStop>[];
        final seen = <String>{};
        for (final key in orderedKeys) {
          if (!seen.add(key)) continue;
          final existing = existingByKey[key];
          final nativeStop = nativeStopsByKey[key];
          if (existing != null) {
            if (nativeStop != null) {
              final nativeUpdatedAt = nativeStop.updatedAt;
              final existingUpdatedAt = existing.updatedAt;
              final nativeIsFresher =
                  nativeUpdatedAt != null &&
                  (existingUpdatedAt == null ||
                      nativeUpdatedAt.isAfter(existingUpdatedAt));
              if (nativeIsFresher ||
                  (existing.etaTimestampsMs.isEmpty &&
                      nativeStop.etaTimestampsMs.isNotEmpty)) {
                existing
                  ..company = nativeStop.company
                  ..etaTimestampsMs = nativeStop.etaTimestampsMs
                  ..remark = nativeStop.remark
                  ..hasError = nativeStop.hasError
                  ..updatedAt = nativeUpdatedAt ?? existing.updatedAt
                  ..lastAttemptAt = nativeUpdatedAt ?? existing.lastAttemptAt
                  ..loading = nativeStop.loading
                  ..lastSyncedStage = nativeStop.lastSyncedStage;
              }
            }
            reconciled.add(existing);
          } else if (nativeStop != null) {
            reconciled.add(nativeStop);
          }
          if (reconciled.length >= maxStops) break;
        }

        _trackedStops
          ..clear()
          ..addAll(reconciled);
      }

      final nextKeys = [for (final item in _trackedStops) item.key];
      final changed =
          previousSupported != _isSupported ||
          !listEquals(previousKeys, nextKeys);
      _syncFreshnessTimer();
      if (changed) {
        _notify();
      }

      if (checkFreshness &&
          _isSupported &&
          _trackedStops.isNotEmpty &&
          _foreground) {
        _onFreshnessTick();
      }
    });
  }

  void _onFreshnessTick() {
    if (_disposed || !_isSupported || !_foreground || _trackedStops.isEmpty) {
      return;
    }
    final now = _service.now();
    final dueStops = <_TrackedLiveStop>[];
    var stageChanged = false;

    for (final item in _trackedStops) {
      final freshness = item.evaluateFreshness(now);
      if (freshness.shouldAutoRefetch) {
        dueStops.add(item);
      } else if (!item.loading &&
          item.lastSyncedStage != null &&
          freshness.stage != item.lastSyncedStage) {
        stageChanged = true;
      }
    }

    if (dueStops.isNotEmpty) {
      unawaited(_fetchDueStops(dueStops));
    } else if (stageChanged &&
        _syncInFlightCount == 0 &&
        _debounceTimer == null) {
      _scheduleDebouncedSync();
    }
  }

  Future<void> _fetchDueStops(List<_TrackedLiveStop> dueStops) async {
    if (_disposed || !_isSupported || dueStops.isEmpty) return;
    final targets = <RouteStop>[];
    var needsInitialLoadingSync = false;
    for (final item in dueStops) {
      if (item.loading) continue;
      item.loading = true;
      if (item.updatedAt == null) {
        needsInitialLoadingSync = true;
      }
      targets.add(item.stop);
    }
    if (targets.isEmpty) return;

    final generation = _fetchGeneration;
    _cancelDebounce();
    if (needsInitialLoadingSync) {
      unawaited(
        _enqueue(() async {
          if (_disposed ||
              !_isSupported ||
              _trackedStops.isEmpty ||
              generation != _fetchGeneration) {
            return;
          }
          await _syncToNative();
        }),
      );
    }

    final results = await Future.wait(
      targets.map((stop) async {
        try {
          final arrivals = await _service.fetchEtas(stop);
          return (
            key: stop.key,
            arrivals: arrivals,
            attemptedAt: _service.now(),
            hasError: false,
          );
        } on BusDataException {
          return (
            key: stop.key,
            arrivals: null as List<BusArrival>?,
            attemptedAt: _service.now(),
            hasError: true,
          );
        }
      }),
    );

    if (_disposed || !_isSupported || generation != _fetchGeneration) return;

    var updatedAny = false;
    for (final result in results) {
      final index = _trackedStops.indexWhere((item) => item.key == result.key);
      if (index < 0) continue;
      final current = _trackedStops[index];
      current.loading = false;
      if (result.hasError) {
        final prevUpdated = current.updatedAt;
        if (prevUpdated == null || result.attemptedAt.isAfter(prevUpdated)) {
          current
            ..lastAttemptAt = result.attemptedAt
            ..hasError = true;
          updatedAny = true;
        }
      } else if (result.arrivals case final List<BusArrival> arrivals) {
        final prevUpdated = current.updatedAt;
        if (prevUpdated != null && !result.attemptedAt.isAfter(prevUpdated)) {
          continue;
        }
        final fields = _extractEtaFields(arrivals);
        current
          ..company = fields.company
          ..etaTimestampsMs = fields.etaTimestampsMs
          ..remark = fields.remark
          ..hasError = false
          ..updatedAt = result.attemptedAt
          ..lastAttemptAt = result.attemptedAt;
        updatedAny = true;
      }
    }

    if (updatedAny && _trackedStops.isNotEmpty) {
      await _enqueue(() async {
        if (_disposed || !_isSupported || _trackedStops.isEmpty) return;
        await _syncToNative();
      });
    }
  }

  void _scheduleDebouncedSync() {
    if (_disposed || !_isSupported || _trackedStops.isEmpty) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_syncDebounce, () {
      _debounceTimer = null;
      if (_disposed || !_isSupported || _trackedStops.isEmpty) return;
      unawaited(
        _enqueue(() async {
          if (_disposed || !_isSupported || _trackedStops.isEmpty) return;
          await _syncToNative();
        }),
      );
    });
  }

  void _cancelDebounce() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void _syncFreshnessTimer() {
    final shouldTick =
        !_disposed && _isSupported && _foreground && _trackedStops.isNotEmpty;
    if (!shouldTick) {
      _stopFreshnessTimer();
      return;
    }
    _freshnessTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _onFreshnessTick();
    });
  }

  void _stopFreshnessTimer() {
    _freshnessTimer?.cancel();
    _freshnessTimer = null;
  }

  Future<_NativeSyncStatus> _syncToNative() async {
    if (_disposed || !_isIosPlatform) return _NativeSyncStatus.failed;
    final now = _service.now();
    final stopsToSync = _trackedStops.take(maxStops).toList(growable: false);
    DateTime? latestUpdatedAt;
    for (final item in stopsToSync) {
      final itemUpdatedAt = item.updatedAt;
      if (itemUpdatedAt != null &&
          (latestUpdatedAt == null || itemUpdatedAt.isAfter(latestUpdatedAt))) {
        latestUpdatedAt = itemUpdatedAt;
      }
      item.lastSyncedStage = item.evaluateFreshness(now).stage;
    }
    final payload = <String, Object?>{
      'updatedAtMs': (latestUpdatedAt ?? now).millisecondsSinceEpoch,
      'stops': <Map<String, Object?>>[
        for (final item in stopsToSync) item.toMap(),
      ],
    };
    _syncInFlightCount++;
    try {
      final response = await _channel.invokeMethod<Object?>(
        'syncStops',
        payload,
      );
      if (response is Map<Object?, Object?>) {
        if (response['ok'] == true) {
          return _NativeSyncStatus.ok;
        }
        if (response['errorCode'] == 'disabled') {
          return _NativeSyncStatus.disabled;
        }
      }
      return _NativeSyncStatus.failed;
    } on MissingPluginException {
      return _NativeSyncStatus.failed;
    } on PlatformException {
      return _NativeSyncStatus.failed;
    } finally {
      _syncInFlightCount--;
      _lastSyncCompletedAt = _service.now();
      if (_syncInFlightCount == 0 && _reconcileAfterSync && !_disposed) {
        _reconcileAfterSync = false;
        unawaited(_reconcileWithNative(checkFreshness: false));
      }
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopFreshnessTimer();
    _cancelDebounce();
    if (_observerRegistered) {
      WidgetsBinding.instance.removeObserver(this);
      _observerRegistered = false;
    }
    if (_initialized && _isIosPlatform) {
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}

/// Displays concise Traditional Chinese feedback after toggling a stop's iOS Live Activity.
void showLiveActivityToggleFeedback(
  BuildContext context, {
  required LiveActivityToggleResult result,
  required String routeNumber,
  required String stopDisplayName,
  required int activeCount,
}) {
  final String message = switch (result) {
    LiveActivityToggleResult.added =>
      '已加入即時動態：$routeNumber（$stopDisplayName）($activeCount/${LiveActivityController.maxStops})',
    LiveActivityToggleResult.removed =>
      activeCount == 0
          ? '已結束即時動態'
          : '已從即時動態移除 $routeNumber（$stopDisplayName）($activeCount/${LiveActivityController.maxStops})',
    LiveActivityToggleResult.limitReached =>
      '即時動態最多可同時追蹤 ${LiveActivityController.maxStops} 個站點，請先取消其中一個。',
    LiveActivityToggleResult.disabledInSettings => '請於 iOS「設定」中開啟「即時動態」權限。',
    LiveActivityToggleResult.failed => '未能更新即時動態，請稍後再試。',
  };
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}
