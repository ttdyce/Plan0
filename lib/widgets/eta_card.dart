import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../live_activity_service.dart';
import '../models.dart';
import '../theme.dart';
import 'bus_ui.dart';
import 'eta_freshness.dart';

export 'eta_freshness.dart' show hasSecondaryArrivalText;

class _EtaSnapshot {
  const _EtaSnapshot({required this.arrivals, required this.updatedAt});

  final List<BusArrival> arrivals;
  final DateTime updatedAt;
}

class _PendingCardEta {
  const _PendingCardEta.success({
    required this.arrivals,
    required this.updatedAt,
  }) : error = null;

  const _PendingCardEta.failure(this.error) : arrivals = null, updatedAt = null;

  final List<BusArrival>? arrivals;
  final DateTime? updatedAt;
  final String? error;
}

/// Coordinates manual refreshes, session-scoped ETA caching, scroll deferral,
/// and a shared 1-second freshness/countdown ticker across attached [EtaCard]s.
class EtaRefreshController {
  final Set<_EtaCardState> _cards = <_EtaCardState>{};
  final Map<String, _EtaSnapshot> _cache = <String, _EtaSnapshot>{};
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  final ValueNotifier<bool> _isFetching = ValueNotifier<bool>(false);
  Timer? _clockTimer;
  bool _disposed = false;
  bool _scrolling = false;
  bool _clockMissedDuringScroll = false;
  bool _fetchingSyncScheduled = false;

  /// Whether an owning scroll view is currently scrolling.
  bool get isScrolling => _scrolling;

  /// Whether any attached active [EtaCard] is currently fetching ETAs.
  ValueListenable<bool> get isFetching => _isFetching;

  /// Updates the scroll state for attached cards, flushing deferred clock ticks
  /// and pending updates/refreshes once scrolling becomes idle.
  void setScrolling(bool scrolling) {
    if (_disposed || _scrolling == scrolling) return;
    _scrolling = scrolling;
    if (!scrolling) {
      if (_clockMissedDuringScroll) {
        _clockMissedDuringScroll = false;
        _clockTick.value++;
      }
      final snapshot = List<_EtaCardState>.of(_cards);
      for (final card in snapshot) {
        card._onScrollIdle();
      }
    }
  }

  /// Refreshes all attached active [EtaCard]s and completes once every
  /// triggered (or already in-flight) refresh finishes.
  Future<void> refresh() {
    if (_disposed || _cards.isEmpty) return Future<void>.value();
    final snapshot = List<_EtaCardState>.of(_cards);
    return Future.wait<void>(
      snapshot.map((card) => card._refresh(manual: true)),
    );
  }

  void dispose() {
    _disposed = true;
    _clockTimer?.cancel();
    _clockTimer = null;
    _cards.clear();
    _cache.clear();
    _clockTick.dispose();
    _isFetching.dispose();
  }

  Listenable get _clockListenable => _clockTick;

  _EtaSnapshot? _readCache(String stopKey) => _cache[stopKey];

  void _writeCache(
    String stopKey,
    List<BusArrival> arrivals,
    DateTime updatedAt,
  ) {
    if (_disposed) return;
    _cache[stopKey] = _EtaSnapshot(
      arrivals: List<BusArrival>.unmodifiable(arrivals),
      updatedAt: updatedAt,
    );
  }

  void _attach(_EtaCardState card) {
    if (_disposed) return;
    _cards.add(card);
    _syncClockTimer();
    _syncFetchingState();
  }

  void _detach(_EtaCardState card) {
    _cards.remove(card);
    _syncClockTimer();
    _syncFetchingState();
  }

  void _syncFetchingState() {
    if (_disposed) return;
    final fetching = _cards.any((card) => card._loading && card._shouldPoll);
    if (_isFetching.value == fetching && !_fetchingSyncScheduled) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_fetchingSyncScheduled) return;
      _fetchingSyncScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fetchingSyncScheduled = false;
        if (_disposed) return;
        final liveFetching = _cards.any(
          (card) => card._loading && card._shouldPoll,
        );
        if (_isFetching.value != liveFetching) {
          _isFetching.value = liveFetching;
        }
      });
      return;
    }
    _isFetching.value = fetching;
  }

  void _syncClockTimer() {
    final shouldTick = !_disposed && _cards.any((card) => card._polling);
    if (!shouldTick) {
      _clockTimer?.cancel();
      _clockTimer = null;
      return;
    }
    if (_clockTimer != null) return;
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _tickFreshness();
    });
  }

  void _tickFreshness() {
    if (_disposed) return;
    if (_scrolling) {
      _clockMissedDuringScroll = true;
      return;
    }
    _clockTick.value++;
    final snapshot = List<_EtaCardState>.of(_cards);
    for (final card in snapshot) {
      card._onFreshnessTick();
    }
  }
}

/// Compact iOS-only toggle button that adds or removes a stop from the
/// Dynamic Island / Lock Screen Live Activity.
class LiveActivityToggleButton extends StatelessWidget {
  const LiveActivityToggleButton({
    super.key,
    required this.controller,
    required this.route,
    required this.stop,
    required this.stopDisplayName,
    this.stopCode,
    this.arrivals,
    this.updatedAt,
    this.accent,
    this.size = 34,
  });

  final LiveActivityController controller;
  final BusRoute route;
  final RouteStop stop;
  final String stopDisplayName;
  final String? stopCode;
  final List<BusArrival>? arrivals;
  final DateTime? updatedAt;
  final Color? accent;
  final double size;

  Future<void> _onPressed(BuildContext context) async {
    final result = await controller.toggleStop(
      route: route,
      stop: stop,
      stopDisplayName: stopDisplayName,
      stopCode: stopCode,
      initialArrivals: arrivals,
      updatedAt: updatedAt,
    );
    switch (result) {
      case LiveActivityToggleResult.added:
        AppHaptics.pin();
      case LiveActivityToggleResult.removed:
        AppHaptics.unpin();
      case LiveActivityToggleResult.limitReached:
      case LiveActivityToggleResult.disabledInSettings:
      case LiveActivityToggleResult.failed:
        AppHaptics.keyTap();
    }
    if (!context.mounted) return;
    showLiveActivityToggleFeedback(
      context,
      result: result,
      routeNumber: route.number,
      stopDisplayName: stopDisplayName,
      activeCount: controller.activeCount,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isSupported) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final tokens = BusTrackerTheme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final tracked = controller.isTracking(stop);
        final effectiveAccent = accent ?? tokens.kmbAccent;
        return IconButton(
          tooltip: tracked ? '從即時動態移除' : '加入即時動態（動態島）',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: tracked
                ? effectiveAccent.withValues(alpha: isDark ? 0.24 : 0.14)
                : Colors.transparent,
            shape: const CircleBorder(),
          ),
          icon: Icon(
            Icons.sensors,
            size: size >= 36 ? 20 : 19,
            color: tracked ? effectiveAccent : tokens.textSecondary,
          ),
          onPressed: () => unawaited(_onPressed(context)),
        );
      },
    );
  }
}

/// Layout variants for [EtaCardView] and [EtaCard].
enum EtaCardLayout {
  /// Route badge + destination on row 1; stop name + pole code on row 2.
  routeAndStop,

  /// Stop sequence + stop name + badges on row 1 (used inside route details).
  stopOnly,

  /// Route badge + destination (+ service chip if special) on row 1 (when grouped by stop).
  routeOnly,

  /// Stop name + pole code on row 1; destination (+ service chip if special) on row 2 (when grouped by route).
  stopAndDestination,
}

/// Stateless presentation widget for an ETA card.
class EtaCardView extends StatelessWidget {
  const EtaCardView({
    super.key,
    required this.route,
    required this.stop,
    required this.stopDisplayName,
    this.stopCode,
    required this.arrivals,
    required this.updatedAt,
    this.lastAttemptAt,
    required this.now,
    this.error,
    this.showInlineError = false,
    this.loading = false,
    this.onRetry,
    this.clockListenable,
    this.showRoute = true,
    this.layout,
    this.highlighted = false,
    this.isClosest = false,
    this.closestDistanceLabel,
    this.onTap,
    this.trailing,
    this.maxContentWidth,
    this.liveActivityController,
    this.showLiveActivityButton = true,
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
  final bool showInlineError;
  final bool loading;
  final VoidCallback? onRetry;
  final Listenable? clockListenable;
  final bool showRoute;
  final EtaCardLayout? layout;
  final bool highlighted;
  final bool isClosest;
  final String? closestDistanceLabel;
  final VoidCallback? onTap;
  final Widget? trailing;
  final double? maxContentWidth;
  final LiveActivityController? liveActivityController;
  final bool showLiveActivityButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isLongWin =
        arrivals?.any((arrival) => arrival.company == 'LWB') ?? false;
    final operatorAccent = isLongWin ? tokens.lwbAccent : tokens.kmbAccent;
    final Color? highlightColor = highlighted
        ? operatorAccent
        : isClosest
        ? tokens.locationAccent
        : null;
    final double highlightAlpha = highlighted
        ? (isDark ? 0.14 : 0.06)
        : (isDark ? 0.16 : 0.07);

    final secondaryStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final effectiveLayout =
        layout ??
        (showRoute ? EtaCardLayout.routeAndStop : EtaCardLayout.stopOnly);
    final reserveSecondRow =
        effectiveLayout == EtaCardLayout.stopOnly &&
        arrivals == null &&
        error == null;
    final hasSecondary = hasSecondaryArrivalText(arrivals);
    final showSecondRow =
        effectiveLayout == EtaCardLayout.routeAndStop ||
        effectiveLayout == EtaCardLayout.stopAndDestination ||
        hasSecondary ||
        reserveSecondRow;
    final clock = clockListenable;

    final Widget row1Left = switch (effectiveLayout) {
      EtaCardLayout.routeAndStop || EtaCardLayout.routeOnly => Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          RouteBadge(
            key: const ValueKey('eta-route-badge'),
            number: route.number,
            accent: operatorAccent,
            compact: true,
          ),
          Text(
            '往 ${route.destination}',
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (effectiveLayout == EtaCardLayout.routeOnly &&
              route.serviceType != 1)
            MetaChip(label: route.serviceLabel),
        ],
      ),
      EtaCardLayout.stopOnly => Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${stop.sequence}. $stopDisplayName',
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (stopCode case final String code)
            StopCodeBadge(key: ValueKey('eta-stop-code-$code'), code: code),
          if (highlighted)
            SelectedStopBadge(
              key: const ValueKey('eta-highlighted-stop-badge'),
              accent: operatorAccent,
            ),
          if (isClosest)
            ClosestStopBadge(
              key: const ValueKey('eta-closest-stop-badge'),
              distanceLabel: closestDistanceLabel,
            ),
        ],
      ),
      EtaCardLayout.stopAndDestination => Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            stopDisplayName,
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (stopCode case final String code)
            StopCodeBadge(key: ValueKey('eta-stop-code-$code'), code: code),
        ],
      ),
    };

    final Widget row2Left = switch (effectiveLayout) {
      EtaCardLayout.routeAndStop => Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            stopDisplayName,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          if (stopCode case final String code)
            StopCodeBadge(key: ValueKey('eta-stop-code-$code'), code: code),
        ],
      ),
      EtaCardLayout.stopAndDestination => Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '往 ${route.destination}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          if (route.serviceType != 1) MetaChip(label: route.serviceLabel),
        ],
      ),
      EtaCardLayout.routeOnly ||
      EtaCardLayout.stopOnly => const SizedBox.shrink(),
    };

    final Widget pillWidget = EtaFreshnessPill(
      identityKey: stop.key,
      arrivals: arrivals,
      updatedAt: updatedAt,
      lastAttemptAt: lastAttemptAt,
      now: now,
      error: error,
      loading: loading,
      clockListenable: clock,
      primaryFontSize: 20,
      fallbackFontSize: 16,
    );

    final Widget secondaryWidget = hasSecondary
        ? SecondaryArrivalLine(
            identityKey: stop.key,
            arrivals: arrivals,
            updatedAt: updatedAt,
            now: now,
            clockListenable: clock,
            textAlign: TextAlign.end,
          )
        : const SizedBox.shrink();

    Widget buildStack(bool showLiveActivity) {
      final liveActivity = showLiveActivity ? liveActivityController : null;
      final hasCallerTrailing = trailing != null;
      final hasAnyTrailing = liveActivity != null || hasCallerTrailing;
      final hasDualTrailing = liveActivity != null && hasCallerTrailing;

      Widget buildContent(double contentWidth) {
        final double rightWidthFactor = hasDualTrailing
            ? 0.36
            : hasAnyTrailing
            ? 0.44
            : 0.55;
        final row1MaxRightWidth = contentWidth.isFinite
            ? contentWidth * rightWidthFactor
            : double.infinity;
        final row2MaxRightWidth = contentWidth.isFinite
            ? contentWidth * 0.55
            : double.infinity;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: row1Left),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: row1MaxRightWidth),
                  child: pillWidget,
                ),
                if (hasAnyTrailing) ...[
                  const SizedBox(width: 4),
                  if (liveActivity != null)
                    LiveActivityToggleButton(
                      controller: liveActivity,
                      route: route,
                      stop: stop,
                      stopDisplayName: stopDisplayName,
                      stopCode: stopCode,
                      arrivals: arrivals,
                      updatedAt: updatedAt,
                      accent: operatorAccent,
                      size: hasCallerTrailing ? 34 : 36,
                    ),
                  if (hasDualTrailing) const SizedBox(width: 2),
                  if (trailing case final Widget trailingWidget) trailingWidget,
                ],
              ],
            ),
            if (showSecondRow) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: row2Left),
                  if (hasSecondary) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: row2MaxRightWidth),
                      child: secondaryWidget,
                    ),
                  ] else if (reserveSecondRow) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: row2MaxRightWidth),
                      child: Opacity(
                        opacity: 0,
                        child: ExcludeSemantics(
                          child: Text(
                            '之後：0 分鐘',
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: secondaryStyle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            if (showInlineError && error != null) ...[
              const SizedBox(height: 8),
              Text(
                arrivals == null
                    ? '未能取得到站時間。$error'
                    : '更新失敗，以上為上次成功取得的資料。$error',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.freshnessStale,
                ),
              ),
              TextButton(
                onPressed: loading ? null : onRetry,
                style: TextButton.styleFrom(foregroundColor: operatorAccent),
                child: const Text('重試'),
              ),
            ],
          ],
        );
      }

      return Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: highlightColor != null ? 7 : 5,
            child: Container(
              key: const ValueKey('eta-card-accent-strip'),
              color: highlightColor ?? operatorAccent,
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(19, 14, hasAnyTrailing ? 10 : 16, 14),
            child: maxContentWidth != null
                ? buildContent(maxContentWidth!)
                : LayoutBuilder(
                    builder: (context, constraints) =>
                        buildContent(constraints.maxWidth),
                  ),
          ),
        ],
      );
    }

    final liveController = showLiveActivityButton
        ? liveActivityController
        : null;
    final Widget stack = liveController != null
        ? ListenableBuilder(
            listenable: liveController,
            builder: (context, _) => buildStack(liveController.isSupported),
          )
        : buildStack(false);

    return Card(
      color: highlightColor != null
          ? Color.alphaBlend(
              highlightColor.withValues(alpha: highlightAlpha),
              tokens.cardSurface,
            )
          : tokens.cardSurface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: highlightColor != null
            ? BorderSide(color: highlightColor, width: 1.5)
            : BorderSide(color: tokens.cardBorder),
      ),
      child: onTap != null ? InkWell(onTap: onTap, child: stack) : stack,
    );
  }
}

/// Card displaying live arrival ETAs and freshness for a [RouteStop].
///
/// Polls every [BusService.refreshInterval] only while mounted, [active] is
/// `true`, and the app lifecycle is resumed; manual refreshes coordinate through
/// [refreshController].
class EtaCard extends StatefulWidget {
  const EtaCard({
    super.key,
    required this.route,
    required this.stop,
    required this.stopName,
    required this.service,
    this.active = true,
    this.showRoute = true,
    this.layout,
    this.highlighted = false,
    this.onTap,
    this.trailing,
    this.refreshController,
    this.maxContentWidth,
    this.liveActivityController,
    this.showLiveActivityButton = true,
  });

  final BusRoute route;
  final RouteStop stop;
  final String stopName;
  final BusService service;
  final bool active;
  final bool showRoute;
  final EtaCardLayout? layout;
  final bool highlighted;
  final VoidCallback? onTap;
  final Widget? trailing;
  final EtaRefreshController? refreshController;
  final double? maxContentWidth;
  final LiveActivityController? liveActivityController;
  final bool showLiveActivityButton;

  @override
  State<EtaCard> createState() => _EtaCardState();
}

class _EtaCardState extends State<EtaCard> with WidgetsBindingObserver {
  List<BusArrival>? _arrivals;
  DateTime? _updatedAt;
  DateTime? _lastAttemptAt;
  String? _error;
  Timer? _localClockTimer;
  ValueNotifier<int>? _localClockTick;
  Completer<void>? _inFlight;
  bool _inFlightManual = false;
  _PendingCardEta? _pendingResult;
  late ({String name, String? code}) _parsedStopName;
  bool _foreground = true;
  bool _polling = false;
  bool _loading = false;
  int _requestId = 0;

  bool get _shouldPoll => widget.active && _foreground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _parsedStopName = BusStop.splitStopName(widget.stopName);
    final cached = widget.refreshController?._readCache(widget.stop.key);
    if (cached != null) {
      _arrivals = cached.arrivals;
      _updatedAt = cached.updatedAt;
      _lastAttemptAt = cached.updatedAt;
    }
    widget.refreshController?._attach(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _syncPolling(initializing: true);
  }

  @override
  void didUpdateWidget(EtaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stopName != widget.stopName) {
      _parsedStopName = BusStop.splitStopName(widget.stopName);
    }
    final controllerChanged =
        oldWidget.refreshController != widget.refreshController;
    if (controllerChanged) {
      oldWidget.refreshController?._detach(this);
      if (widget.refreshController != null) {
        _stopLocalClock();
      }
      widget.refreshController?._attach(this);
    }
    final stopChanged = oldWidget.stop.key != widget.stop.key;
    final serviceChanged = oldWidget.service != widget.service;
    if (stopChanged || serviceChanged) {
      _stopPolling();
      _requestId++;
      _completeInFlight();
      _inFlightManual = false;
      _pendingResult = null;
      _loading = false;
      _arrivals = null;
      _updatedAt = null;
      _lastAttemptAt = null;
      _error = null;
      if (!serviceChanged) {
        final cached = widget.refreshController?._readCache(widget.stop.key);
        if (cached != null) {
          _arrivals = cached.arrivals;
          _updatedAt = cached.updatedAt;
          _lastAttemptAt = cached.updatedAt;
        }
      }
    } else if (controllerChanged) {
      _syncClock();
    }
    _syncPolling(initializing: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    _syncPolling();
    if (_foreground && mounted) {
      setState(() {});
    }
  }

  EtaFreshnessState _evaluateFreshness() {
    return EtaFreshnessState.evaluate(
      now: widget.service.now(),
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      loading: _loading,
      hasError: _error != null,
    );
  }

  void _onFreshnessTick({bool initializing = false}) {
    if (!mounted || !_shouldPoll) return;
    if (widget.refreshController?.isScrolling ?? false) return;
    if (_evaluateFreshness().shouldAutoRefetch) {
      unawaited(_refresh(initializing: initializing));
    }
  }

  void _syncPolling({bool initializing = false}) {
    if (!_shouldPoll) {
      _stopPolling();
      widget.refreshController?._syncClockTimer();
      widget.refreshController?._syncFetchingState();
    } else if (!_polling) {
      _polling = true;
      _syncClock();
      widget.refreshController?._syncFetchingState();
      _onFreshnessTick(initializing: initializing);
    } else {
      widget.refreshController?._syncFetchingState();
    }
  }

  void _syncClock() {
    final controller = widget.refreshController;
    if (controller != null) {
      _stopLocalClock();
      controller._syncClockTimer();
      return;
    }
    if (!mounted || !_polling) {
      _stopLocalClock();
      return;
    }
    _localClockTick ??= ValueNotifier<int>(0);
    _localClockTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_polling) return;
      _localClockTick?.value++;
      _onFreshnessTick();
    });
  }

  void _stopLocalClock() {
    _localClockTimer?.cancel();
    _localClockTimer = null;
  }

  void _stopPolling() {
    _polling = false;
    _stopLocalClock();
    widget.refreshController?._syncFetchingState();
  }

  void _completeInFlight() {
    final inFlight = _inFlight;
    _inFlight = null;
    if (inFlight != null && !inFlight.isCompleted) {
      inFlight.complete();
    }
  }

  void _onScrollIdle() {
    if (!mounted || !_shouldPoll) return;
    final pending = _pendingResult;
    if (pending != null) {
      _pendingResult = null;
      setState(() {
        if (pending.error case final String error) {
          _error = error;
        } else {
          _arrivals = pending.arrivals;
          _updatedAt = pending.updatedAt;
          _error = null;
        }
      });
    }
    _onFreshnessTick();
  }

  Future<void> _refresh({bool manual = false, bool initializing = false}) {
    if (!mounted || !_shouldPoll) return Future<void>.value();
    final existing = _inFlight;
    if (existing != null) {
      if (manual) {
        _inFlightManual = true;
      }
      return existing.future;
    }

    _inFlightManual = manual;

    final requestId = ++_requestId;
    final completer = Completer<void>();
    _inFlight = completer;
    if (initializing) {
      _loading = true;
    } else {
      setState(() => _loading = true);
    }
    widget.refreshController?._syncFetchingState();
    unawaited(_runRefresh(requestId, completer));
    return completer.future;
  }

  Future<void> _runRefresh(int requestId, Completer<void> completer) async {
    final stopKey = widget.stop.key;
    final controller = widget.refreshController;
    try {
      final arrivals = await widget.service.fetchEtas(widget.stop);
      final fetchedAt = widget.service.now();
      controller?._writeCache(stopKey, arrivals, fetchedAt);
      widget.liveActivityController?.recordArrivals(
        widget.stop,
        arrivals,
        fetchedAt,
      );
      if (!mounted || requestId != _requestId) return;
      _lastAttemptAt = fetchedAt;
      if (!_inFlightManual &&
          (widget.refreshController?.isScrolling ?? false)) {
        _pendingResult = _PendingCardEta.success(
          arrivals: arrivals,
          updatedAt: fetchedAt,
        );
        _loading = false;
      } else {
        _pendingResult = null;
        setState(() {
          _arrivals = arrivals;
          _updatedAt = fetchedAt;
          _error = null;
          _loading = false;
        });
      }
      if (_shouldPoll) {
        _syncClock();
      }
    } on BusDataException catch (error) {
      if (!mounted || requestId != _requestId) return;
      _lastAttemptAt = widget.service.now();
      if (!_inFlightManual &&
          (widget.refreshController?.isScrolling ?? false)) {
        _pendingResult = _PendingCardEta.failure(error.message);
        _loading = false;
      } else {
        _pendingResult = null;
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    } finally {
      if (identical(_inFlight, completer)) {
        _inFlight = null;
        _inFlightManual = false;
      }
      if (mounted && requestId == _requestId && _loading) {
        _loading = false;
      }
      controller?._syncFetchingState();
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  @override
  void dispose() {
    widget.refreshController?._detach(this);
    WidgetsBinding.instance.removeObserver(this);
    _stopPolling();
    _localClockTick?.dispose();
    _localClockTick = null;
    _requestId++;
    _completeInFlight();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock =
        widget.refreshController?._clockListenable ??
        (_localClockTick ??= ValueNotifier<int>(0));
    return EtaCardView(
      route: widget.route,
      stop: widget.stop,
      stopDisplayName: _parsedStopName.name,
      stopCode: _parsedStopName.code,
      arrivals: _arrivals,
      updatedAt: _updatedAt,
      lastAttemptAt: _lastAttemptAt,
      now: widget.service.now,
      error: _error,
      showInlineError: true,
      loading: _loading,
      onRetry: _shouldPoll
          ? () {
              AppHaptics.refresh();
              unawaited(_refresh(manual: true));
            }
          : null,
      clockListenable: clock,
      showRoute: widget.showRoute,
      layout: widget.layout,
      highlighted: widget.highlighted,
      onTap: widget.onTap,
      trailing: widget.trailing,
      maxContentWidth: widget.maxContentWidth,
      liveActivityController: widget.liveActivityController,
      showLiveActivityButton: widget.showLiveActivityButton,
    );
  }
}
