import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bus_service.dart';
import '../haptics.dart';
import '../home_store.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/bus_ui.dart';
import '../widgets/route_search_keyboard.dart';

/// Route number search screen with custom keypad filtering and route pinning.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.catalog,
    required this.controller,
    required this.homeStore,
    required this.active,
    this.focusRequest = 0,
    required this.onOpenRoute,
  });

  final CachedData<Catalog> catalog;
  final TextEditingController controller;
  final HomeStore homeStore;
  final bool active;

  /// Monotonic counter incremented when the user navigates to search to
  /// focus the input and open the keypad immediately.
  final int focusRequest;
  final ValueChanged<BusRoute> onOpenRoute;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _focusNode = FocusNode();
  bool _keyboardVisible = false;
  int? _pendingFocusRequest;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    if (widget.active && widget.focusRequest > 0) {
      _scheduleFocusSearch();
    }
  }

  @override
  void didUpdateWidget(covariant SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) {
      _pendingFocusRequest = null;
      _focusNode.unfocus();
      _keyboardVisible = false;
    } else if (widget.active && widget.focusRequest != oldWidget.focusRequest) {
      _scheduleFocusSearch();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final visible = widget.active && _focusNode.hasFocus;
    if (_keyboardVisible != visible && mounted) {
      setState(() => _keyboardVisible = visible);
    }
  }

  void _scheduleFocusSearch() {
    final request = widget.focusRequest;
    _pendingFocusRequest = request;
    _keyboardVisible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active || _pendingFocusRequest != request) {
        return;
      }
      _pendingFocusRequest = null;
      if (!_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
      if (!_keyboardVisible) {
        setState(() => _keyboardVisible = true);
      }
    });
  }

  void _showKeyboard() {
    _pendingFocusRequest = null;
    _focusNode.requestFocus();
    if (!_keyboardVisible) setState(() => _keyboardVisible = true);
  }

  void _hideKeyboard() {
    _pendingFocusRequest = null;
    _focusNode.unfocus();
    if (_keyboardVisible) setState(() => _keyboardVisible = false);
  }

  void _insert(String text) {
    widget.controller.value = applyRouteSearchInsert(
      widget.controller.value,
      text,
    );
  }

  void _backspace() {
    widget.controller.value = applyRouteSearchBackspace(
      widget.controller.value,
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

  void _openRoute(BusRoute route) {
    _hideKeyboard();
    unawaited(widget.homeStore.recordSearchHistoryRoute(route));
    widget.onOpenRoute(route);
  }

  Future<void> _togglePinRoute(BusRoute route) async {
    final wasPinned = widget.homeStore.isRoutePinned(route);
    if (wasPinned) {
      AppHaptics.unpin();
    } else {
      AppHaptics.pin();
    }
    final pinned = await widget.homeStore.toggleRoute(route);
    if (!mounted) return;
    _showSnackBar(
      context,
      pinned ? '已置頂路線 ${route.number} 到主頁' : '已取消置頂路線 ${route.number}',
    );
  }

  Widget _buildPinButton(BusRoute route) {
    final tokens = BusTrackerTheme.of(context);
    final loaded = widget.homeStore.loaded;
    final pinned = loaded && widget.homeStore.isRoutePinned(route);
    return IconButton(
      tooltip: pinned ? '取消置頂路線' : '置頂路線',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      icon: Icon(
        pinned ? Icons.push_pin : Icons.push_pin_outlined,
        size: 20,
        color: !loaded
            ? null
            : (pinned ? tokens.kmbAccent : tokens.textSecondary),
      ),
      onPressed: loaded ? () => unawaited(_togglePinRoute(route)) : null,
    );
  }

  Widget _buildRouteListBody({
    required BuildContext context,
    required String query,
    required List<BusRoute> routes,
  }) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    if (query.trim().isEmpty) {
      final historyCollection = widget.homeStore.searchHistoryCollection;
      final historyEntries =
          <({PinnedRoute pinned, BusRoute route, int originalIndex})>[
            for (var i = 0; i < historyCollection.routes.length; i++)
              if (widget.catalog.data.routesByKey[historyCollection
                      .routes[i]
                      .routeKey]
                  case final BusRoute route)
                (
                  pinned: historyCollection.routes[i],
                  route: route,
                  originalIndex: i,
                ),
          ];

      if (historyEntries.isNotEmpty) {
        return CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              sliver: SliverToBoxAdapter(
                child: CollectionSectionHeader(
                  title: historyCollection.name,
                  trailing: TextButton(
                    onPressed: () {
                      AppHaptics.clearAll();
                      final prevStops = List<RouteStop>.of(
                        historyCollection.stops,
                      );
                      final prevRoutes = List<PinnedRoute>.of(
                        historyCollection.routes,
                      );
                      unawaited(
                        widget.homeStore.clearCollection(
                          BookmarkCollection.searchHistoryId,
                        ),
                      );
                      _showSnackBar(
                        context,
                        '已清除搜尋紀錄',
                        action: SnackBarAction(
                          label: '復原',
                          onPressed: () {
                            AppHaptics.undo();
                            unawaited(
                              widget.homeStore.restoreCollection(
                                BookmarkCollection.searchHistoryId,
                                prevStops,
                                prevRoutes,
                              ),
                            );
                          },
                        ),
                      );
                    },
                    child: const Text('清除'),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: historyEntries.length,
                itemBuilder: (context, index) {
                  final entry = historyEntries[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DismissibleCollectionItem(
                      dismissKey: ValueKey(
                        'dismiss-search-history-${entry.pinned.key}',
                      ),
                      onDismissed: () {
                        AppHaptics.remove();
                        unawaited(
                          widget.homeStore.removeRouteFromCollection(
                            BookmarkCollection.searchHistoryId,
                            entry.pinned,
                          ),
                        );
                        _showSnackBar(
                          context,
                          '已移除搜尋紀錄 ${entry.route.number}',
                          action: SnackBarAction(
                            label: '復原',
                            onPressed: () {
                              AppHaptics.undo();
                              unawaited(
                                widget.homeStore.insertRouteInCollection(
                                  BookmarkCollection.searchHistoryId,
                                  entry.originalIndex,
                                  entry.pinned,
                                ),
                              );
                            },
                          ),
                        );
                      },
                      child: RouteInfoCard(
                        route: entry.route,
                        onTap: () => _openRoute(entry.route),
                        trailing: _buildPinButton(entry.route),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
              sliver: SliverToBoxAdapter(
                child: CollectionSectionHeader(title: '全部路線'),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverList.builder(
                itemCount: routes.length,
                itemBuilder: (context, index) {
                  final route = routes[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: RouteInfoCard(
                      route: route,
                      onTap: () => _openRoute(route),
                      trailing: _buildPinButton(route),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      }
    }

    if (routes.isEmpty) {
      return Center(
        child: Text(
          '找不到符合的路線',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: routes.length,
      itemBuilder: (context, index) {
        final route = routes[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: RouteInfoCard(
            route: route,
            onTap: () => _openRoute(route),
            trailing: _buildPinButton(route),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    return ListenableBuilder(
      listenable: widget.homeStore,
      builder: (context, _) {
        return ValueListenableBuilder<TextEditingValue>(
          valueListenable: widget.controller,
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
                    key: const ValueKey('route-search-field'),
                    controller: widget.controller,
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
                                widget.controller.clear();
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
                  child: _buildRouteListBody(
                    context: context,
                    query: value.text,
                    routes: routes,
                  ),
                ),
                if (_keyboardVisible && widget.active)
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
        );
      },
    );
  }
}
