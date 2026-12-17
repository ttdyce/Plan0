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

  Future<void> _togglePinRoute(BusRoute route) async {
    final wasPinned = widget.homeStore.isRoutePinned(route);
    if (wasPinned) {
      AppHaptics.unpin();
    } else {
      AppHaptics.pin();
    }
    final pinned = await widget.homeStore.toggleRoute(route);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          pinned ? '已置頂路線 ${route.number} 到主頁' : '已取消置頂路線 ${route.number}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, child) {
        final routes = widget.catalog.data.search(value.text);
        final nextCharacters = widget.catalog.data.validNextCharacters(
          value.text,
          selectionStart: value.selection.isValid
              ? value.selection.start
              : null,
          selectionEnd: value.selection.isValid ? value.selection.end : null,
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
                  prefixIcon: Icon(Icons.search, color: tokens.textSecondary),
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
                    borderSide: BorderSide(color: tokens.kmbAccent, width: 1.5),
                  ),
                  suffixIcon: value.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜尋',
                          onPressed: () {
                            AppHaptics.clearSearch();
                            widget.controller.clear();
                          },
                          icon: Icon(Icons.clear, color: tokens.textSecondary),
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
                              side: BorderSide(color: tokens.cardBorder),
                            ),
                            child: InkWell(
                              onTap: () {
                                _hideKeyboard();
                                widget.onOpenRoute(route);
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        RouteBadge(number: route.number),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            '往 ${route.destination}',
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  color: tokens.textPrimary,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                        ListenableBuilder(
                                          listenable: widget.homeStore,
                                          builder: (context, _) {
                                            final loaded =
                                                widget.homeStore.loaded;
                                            final pinned =
                                                loaded &&
                                                widget.homeStore.isRoutePinned(
                                                  route,
                                                );
                                            return IconButton(
                                              tooltip: pinned
                                                  ? '取消置頂路線'
                                                  : '置頂路線',
                                              visualDensity:
                                                  VisualDensity.compact,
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
                                                          : tokens
                                                                .textSecondary),
                                              ),
                                              onPressed: loaded
                                                  ? () => unawaited(
                                                      _togglePinRoute(route),
                                                    )
                                                  : null,
                                            );
                                          },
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
                                        MetaChip(label: route.direction.label),
                                        MetaChip(label: route.serviceLabel),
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
  }
}
