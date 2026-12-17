import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../location_service.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/bus_ui.dart';
import '../widgets/route_search_keyboard.dart';
import '../widgets/stop_list_scroll.dart';

/// Multi-step route and stop picker for adding pinned stops to the home screen.
class RouteStopPickerScreen extends StatefulWidget {
  const RouteStopPickerScreen({
    super.key,
    required this.catalog,
    required this.service,
    required this.homeStore,
    this.locationService,
  });

  final CachedData<Catalog> catalog;
  final BusService service;
  final HomeStore homeStore;
  final LocationService? locationService;

  @override
  State<RouteStopPickerScreen> createState() => _RouteStopPickerScreenState();
}

class _RouteStopPickerScreenState extends State<RouteStopPickerScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _keyboardVisible = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final visible = _focusNode.hasFocus;
    if (_keyboardVisible != visible && mounted) {
      setState(() => _keyboardVisible = visible);
    }
  }

  void _showKeyboard() {
    _focusNode.requestFocus();
    if (!_keyboardVisible) setState(() => _keyboardVisible = true);
  }

  void _hideKeyboard() {
    _focusNode.unfocus();
    if (_keyboardVisible) setState(() => _keyboardVisible = false);
  }

  void _insert(String text) {
    _controller.value = applyRouteSearchInsert(_controller.value, text);
  }

  void _backspace() {
    _controller.value = applyRouteSearchBackspace(_controller.value);
  }

  Future<void> _openStopSelection(BusRoute route) async {
    _hideKeyboard();
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => _StopSelectionScreen(
          route: route,
          catalog: widget.catalog,
          service: widget.service,
          homeStore: widget.homeStore,
          locationService: widget.locationService ?? const LocationService(),
        ),
      ),
    );
    if (done == true && mounted) {
      Navigator.of(context).pop<void>();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('新增常用站點')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, child) {
                final routes = widget.catalog.data.search(value.text);
                final nextCharacters = widget.catalog.data.validNextCharacters(
                  value.text,
                  selectionStart: value.selection.isValid
                      ? value.selection.start
                      : null,
                  selectionEnd: value.selection.isValid
                      ? value.selection.end
                      : null,
                );
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                      child: TextField(
                        key: const ValueKey('picker-route-search-field'),
                        controller: _controller,
                        focusNode: _focusNode,
                        keyboardType: TextInputType.none,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.search,
                        onTap: _showKeyboard,
                        onSubmitted: (_) => _hideKeyboard(),
                        style: TextStyle(color: tokens.textPrimary),
                        decoration: InputDecoration(
                          labelText: '路線編號',
                          hintText: '例如：72A',
                          labelStyle: TextStyle(color: tokens.textSecondary),
                          hintStyle: TextStyle(color: tokens.textSecondary),
                          filled: true,
                          fillColor: tokens.cardSurface,
                          prefixIcon: Icon(
                            Icons.search,
                            color: tokens.textSecondary,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: tokens.cardBorder),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: tokens.cardBorder),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: tokens.kmbAccent,
                              width: 1.5,
                            ),
                          ),
                          suffixIcon: value.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清除搜尋',
                                  onPressed: () {
                                    AppHaptics.clearSearch();
                                    _controller.clear();
                                  },
                                  icon: Icon(
                                    Icons.clear,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    if (widget.catalog.warning case final String warning)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: DataNotice(message: warning),
                      ),
                    Expanded(
                      child: routes.isEmpty
                          ? Center(
                              child: Text(
                                '找不到符合的路線',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: tokens.textSecondary,
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: routes.length,
                              itemBuilder: (context, index) {
                                final route = routes[index];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Card(
                                    color: tokens.cardSurface,
                                    elevation: 0,
                                    surfaceTintColor: Colors.transparent,
                                    clipBehavior: Clip.antiAlias,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      side: BorderSide(
                                        color: tokens.cardBorder,
                                      ),
                                    ),
                                    child: InkWell(
                                      onTap: () =>
                                          unawaited(_openStopSelection(route)),
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                RouteBadge(
                                                  number: route.number,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    '往 ${route.destination}',
                                                    style: theme
                                                        .textTheme
                                                        .titleMedium
                                                        ?.copyWith(
                                                          color: tokens
                                                              .textPrimary,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.chevron_right,
                                                  color: tokens.textSecondary,
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              '${route.origin} → ${route.destination}',
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color: tokens.textSecondary,
                                                  ),
                                            ),
                                            const SizedBox(height: 10),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 6,
                                              children: [
                                                MetaChip(
                                                  label: route.direction.label,
                                                ),
                                                MetaChip(
                                                  label: route.serviceLabel,
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    if (_keyboardVisible)
                      RouteSearchKeyboard(
                        enabledDigits: nextCharacters.digits,
                        enabledLetters: nextCharacters.letters,
                        onInsert: _insert,
                        onBackspace: _backspace,
                        onDone: _hideKeyboard,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StopSelectionScreen extends StatefulWidget {
  const _StopSelectionScreen({
    required this.route,
    required this.catalog,
    required this.service,
    required this.homeStore,
    required this.locationService,
  });

  final BusRoute route;
  final CachedData<Catalog> catalog;
  final BusService service;
  final HomeStore homeStore;
  final LocationService locationService;

  @override
  State<_StopSelectionScreen> createState() => _StopSelectionScreenState();
}

class _StopSelectionScreenState extends State<_StopSelectionScreen> {
  late BusRoute _activeRoute;
  late Future<CachedData<List<RouteStop>>> _stops;
  LocationSuccess? _userLocation;
  int _locationRequestId = 0;

  @override
  void initState() {
    super.initState();
    _activeRoute = widget.route;
    _stops = widget.service.loadRouteStops(_activeRoute);
    unawaited(_loadLocationOnce());
  }

  @override
  void didUpdateWidget(_StopSelectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.service != widget.service) {
      _activeRoute = widget.route;
      _stops = widget.service.loadRouteStops(_activeRoute);
    }
    if (oldWidget.route.key != widget.route.key ||
        oldWidget.locationService != widget.locationService) {
      _userLocation = null;
      unawaited(_loadLocationOnce());
    }
  }

  @override
  void dispose() {
    _locationRequestId++;
    super.dispose();
  }

  Future<void> _loadLocationOnce() async {
    final requestId = ++_locationRequestId;
    final result = await widget.locationService.getCurrentLocation();
    if (!mounted || requestId != _locationRequestId) return;
    if (result case final LocationSuccess location) {
      setState(() => _userLocation = location);
    }
  }

  void _reverseRoute(BusRoute opposite) {
    AppHaptics.tabSwitch();
    setState(() {
      _activeRoute = opposite;
      _stops = widget.service.loadRouteStops(opposite);
    });
  }

  void _reload() {
    AppHaptics.refresh();
    setState(() {
      _stops = widget.service.loadRouteStops(_activeRoute, forceRefresh: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final oppositeRoute = widget.catalog.data.oppositeRoute(_activeRoute);

    return Scaffold(
      appBar: AppBar(
        title: Text('選擇站點 · ${_activeRoute.number}'),
        actions: [
          if (oppositeRoute != null)
            IconButton(
              tooltip: '相反方向（往 ${oppositeRoute.destination}）',
              onPressed: () => _reverseRoute(oppositeRoute),
              icon: const Icon(Icons.swap_horiz),
            ),
          TextButton(
            onPressed: () {
              AppHaptics.confirmDone();
              Navigator.of(context).pop<bool>(true);
            },
            style: TextButton.styleFrom(
              foregroundColor: tokens.kmbAccent,
              textStyle: const TextStyle(fontWeight: FontWeight.w700),
            ),
            child: const Text('完成'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: FutureBuilder<CachedData<List<RouteStop>>>(
              future: _stops,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return DataError(
                    message: '未能載入站點資料。\n${snapshot.error}',
                    onRetry: _reload,
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _StopSelectionList(
                  key: ObjectKey(_stops),
                  route: _activeRoute,
                  catalog: widget.catalog,
                  result: snapshot.requireData,
                  homeStore: widget.homeStore,
                  userLocation: _userLocation,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

enum _InitialScrollPhase { ready, measuring, jumping }

class _StopSelectionList extends StatefulWidget {
  const _StopSelectionList({
    super.key,
    required this.route,
    required this.catalog,
    required this.result,
    required this.homeStore,
    required this.userLocation,
  });

  final BusRoute route;
  final CachedData<Catalog> catalog;
  final CachedData<List<RouteStop>> result;
  final HomeStore homeStore;
  final LocationSuccess? userLocation;

  @override
  State<_StopSelectionList> createState() => _StopSelectionListState();
}

class _StopSelectionListState extends State<_StopSelectionList> {
  static const _listPadding = 16.0;
  static const _maxJumpAdjustments = 2;

  final _measureTargetKey = GlobalKey();
  final _measurePrev1Key = GlobalKey();
  final _measurePrev2Key = GlobalKey();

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
  late List<({String name, String? code})> _parsedStops;
  ({int index, double distanceMeters})? _closestStop;
  String? _closestDistanceLabel;

  double? _pendingScrollOffset;
  int _jumpAdjustments = 0;
  bool _hasAutoScrolledToClosest = false;
  bool _userHasScrolled = false;
  bool _measuringClosestStop = false;

  @override
  void initState() {
    super.initState();
    _parsedStops = _buildParsedStops();
    _updateClosestStop();
    if (_closestStop == null) {
      _phase = _InitialScrollPhase.ready;
      _scrollController = ScrollController();
    } else {
      _phase = _InitialScrollPhase.measuring;
      _measureController = ScrollController();
      _hasAutoScrolledToClosest = true;
      WidgetsBinding.instance.addPostFrameCallback(_measureAndJump);
    }
  }

  @override
  void didUpdateWidget(_StopSelectionList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dataChanged =
        oldWidget.result.data != widget.result.data ||
        oldWidget.catalog.data != widget.catalog.data;
    if (dataChanged) {
      _parsedStops = _buildParsedStops();
    }
    if (dataChanged || oldWidget.userLocation != widget.userLocation) {
      _updateClosestStop();
    }
    if (_closestStop != null &&
        !_hasAutoScrolledToClosest &&
        !_userHasScrolled &&
        _phase == _InitialScrollPhase.ready) {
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
        } else {
          setState(() {
            _closestMeasureController?.dispose();
            _closestMeasureController = ScrollController();
            _measuringClosestStop = true;
          });
          WidgetsBinding.instance.addPostFrameCallback(
            _measureAndScrollToClosest,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _measureController?.dispose();
    _closestMeasureController?.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  List<({String name, String? code})> _buildParsedStops() {
    final stopsById = widget.catalog.data.stopsById;
    return widget.result.data
        .map((stop) {
          final raw = stopsById[stop.stopId]?.name ?? '站名未提供（${stop.stopId}）';
          return BusStop.splitStopName(raw);
        })
        .toList(growable: false);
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

  void _measureAndJump(Duration _) {
    if (!mounted || _phase != _InitialScrollPhase.measuring) return;
    final measureController = _measureController;
    _measureController = null;
    final closestIndex = _closestStop?.index ?? -1;
    final targetRaw = closestIndex >= 0
        ? revealOffsetForKey(_measureTargetKey)
        : null;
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
    final prev1Raw = closestIndex >= 1
        ? revealOffsetForKey(_measurePrev1Key)
        : null;
    final prev2Raw = closestIndex >= 2
        ? revealOffsetForKey(_measurePrev2Key)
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

  void _measureAndScrollToClosest(Duration _) {
    if (!mounted) return;
    final measureController = _closestMeasureController;
    _closestMeasureController = null;

    final closest = _closestStop;
    final targetRaw = closest != null
        ? revealOffsetForKey(_closestMeasureTargetKey)
        : null;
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
        closest == null ||
        _scrollController == null ||
        targetRaw == null) {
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
                  const SizedBox(height: 10),
                  Text(
                    '點選站點加入主頁',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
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
          if (widget.homeStore.warning case final String warning)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: DataNotice(message: warning),
            ),
        ],
      ),
    );
  }

  Widget _buildStopCard(
    BuildContext context,
    RouteStop stop,
    ({String name, String? code}) parsed, {
    required bool loaded,
    required bool pinned,
    required bool isClosest,
    required String? closestDistanceLabel,
    required bool interactive,
  }) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final Color? highlightColor = pinned
        ? tokens.kmbAccent
        : isClosest
        ? tokens.locationAccent
        : null;
    final double highlightAlpha = pinned
        ? (isDark ? 0.14 : 0.06)
        : (isDark ? 0.16 : 0.07);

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
      child: InkWell(
        onTap: interactive && loaded
            ? () {
                if (pinned) {
                  AppHaptics.unpin();
                } else {
                  AppHaptics.pin();
                }
                unawaited(widget.homeStore.toggleStop(stop));
              }
            : null,
        child: Stack(
          children: [
            if (highlightColor != null)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 5,
                child: ColoredBox(color: highlightColor),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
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
                          '${stop.sequence}. ${parsed.name}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (parsed.code case final String code)
                          StopCodeBadge(code: code),
                        if (isClosest)
                          ClosestStopBadge(
                            key: interactive
                                ? const ValueKey('picker-closest-stop-badge')
                                : null,
                            distanceLabel: closestDistanceLabel,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Opacity(
                    opacity: loaded ? 1 : 0.45,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          pinned
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          size: 20,
                          color: pinned
                              ? tokens.kmbAccent
                              : tokens.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          pinned ? '已加入' : '加入',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: pinned
                                ? tokens.kmbAccent
                                : tokens.textSecondary,
                            fontWeight: pinned
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final stops = widget.result.data;
    final closestIndex = _closestStop?.index ?? -1;

    if (_phase == _InitialScrollPhase.measuring) {
      return IgnorePointer(
        child: ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: SingleChildScrollView(
              controller: _measureController,
              padding: const EdgeInsets.all(_listPadding),
              child: ListenableBuilder(
                listenable: widget.homeStore,
                builder: (context, _) {
                  final loaded = widget.homeStore.loaded;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeader(context),
                      for (var i = 0; i < stops.length; i++)
                        Padding(
                          key: i == closestIndex
                              ? _measureTargetKey
                              : i == closestIndex - 1
                              ? _measurePrev1Key
                              : i == closestIndex - 2
                              ? _measurePrev2Key
                              : null,
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _buildStopCard(
                            context,
                            stops[i],
                            _parsedStops[i],
                            loaded: loaded,
                            pinned:
                                loaded &&
                                widget.homeStore.isStopPinned(stops[i]),
                            isClosest: i == closestIndex,
                            closestDistanceLabel: _closestDistanceLabel,
                            interactive: false,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    final ready = _phase == _InitialScrollPhase.ready;
    return ListenableBuilder(
      listenable: widget.homeStore,
      builder: (context, _) {
        final loaded = widget.homeStore.loaded;
        final liveContent = IgnorePointer(
          ignoring: !ready,
          child: Opacity(
            opacity: ready ? 1 : 0,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (isUserScrollNotification(notification)) {
                  _userHasScrolled = true;
                }
                return false;
              },
              child: ListView.builder(
                controller: _scrollController,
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
                  final pinned = loaded && widget.homeStore.isStopPinned(stop);
                  final isClosest = stopIndex == closestIndex;
                  final key = closestIndex >= 0
                      ? (stopIndex == closestIndex
                            ? _liveClosestKey
                            : stopIndex == closestIndex - 1
                            ? _liveClosestPrev1Key
                            : stopIndex == closestIndex - 2
                            ? _liveClosestPrev2Key
                            : null)
                      : null;
                  return Padding(
                    key: key,
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildStopCard(
                      context,
                      stop,
                      parsed,
                      loaded: loaded,
                      pinned: pinned,
                      isClosest: isClosest,
                      closestDistanceLabel: _closestDistanceLabel,
                      interactive: true,
                    ),
                  );
                },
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
                                child: _buildStopCard(
                                  context,
                                  stops[i],
                                  _parsedStops[i],
                                  loaded: loaded,
                                  pinned:
                                      loaded &&
                                      widget.homeStore.isStopPinned(stops[i]),
                                  isClosest: i == closestIndex,
                                  closestDistanceLabel: _closestDistanceLabel,
                                  interactive: false,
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
