import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Persisted store of user-pinned [RouteStop] and [PinnedRoute] bookmarks.
///
/// Bookmarks are stored under `plan0.v1.home_customization` in
/// `SharedPreferences`. Mutations wait for initial [load] completion and execute
/// sequentially so pre-load operations cannot overwrite saved bookmarks.
class HomeStore extends ChangeNotifier {
  HomeStore({
    this._preferences,
    Future<SharedPreferences> Function()? preferencesProvider,
  }) : _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance;

  static const _storageKey = 'plan0.v1.home_customization';

  SharedPreferences? _preferences;
  final Future<SharedPreferences> Function() _preferencesProvider;
  final List<RouteStop> _pinnedStops = [];
  final List<PinnedRoute> _pinnedRoutes = [];
  HomeGroupBy _groupBy = HomeGroupBy.none;
  bool _loaded = false;
  bool _disposed = false;
  String? _warning;
  Future<void>? _loadFuture;
  Future<void> _mutationChain = Future<void>.value();
  Future<void>? _saveLoop;
  bool _saveDirty = false;

  bool get loaded => _loaded;
  List<RouteStop> get pinnedStops => List.unmodifiable(_pinnedStops);
  List<PinnedRoute> get pinnedRoutes => List.unmodifiable(_pinnedRoutes);
  HomeGroupBy get groupBy => _groupBy;
  bool get isEmpty => _pinnedStops.isEmpty && _pinnedRoutes.isEmpty;
  String? get warning => _warning;

  bool isStopPinned(RouteStop stop) {
    return _pinnedStops.any((item) => item.key == stop.key);
  }

  bool isRoutePinned(BusRoute route) {
    return _pinnedRoutes.any((item) => item.routeKey == route.key);
  }

  /// Loads persisted bookmarks once from `SharedPreferences`.
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadInternal();
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _mutationChain = _mutationChain.then((_) async {
      try {
        await load();
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  /// Toggles [stop] in [pinnedStops], returning `true` if added.
  Future<bool> toggleStop(RouteStop stop) {
    return _enqueue(() async {
      final index = _pinnedStops.indexWhere((item) => item.key == stop.key);
      final bool added;
      if (index >= 0) {
        _pinnedStops.removeAt(index);
        added = false;
      } else {
        _pinnedStops.add(stop);
        added = true;
      }
      _notify();
      await _persist();
      return added;
    });
  }

  /// Inserts [stop] at clamped [index] if not already present.
  Future<void> insertStop(int index, RouteStop stop) {
    return _enqueue(() async {
      if (_pinnedStops.any((item) => item.key == stop.key)) return;
      final target = index.clamp(0, _pinnedStops.length);
      _pinnedStops.insert(target, stop);
      _notify();
      await _persist();
    });
  }

  /// Removes [stop] from [pinnedStops] if present.
  Future<void> removeStop(RouteStop stop) {
    return _enqueue(() async {
      final index = _pinnedStops.indexWhere((item) => item.key == stop.key);
      if (index < 0) return;
      _pinnedStops.removeAt(index);
      _notify();
      await _persist();
    });
  }

  /// Moves the pinned stop at [oldIndex] to [newIndex], where [newIndex] is
  /// the destination index after removing the item at [oldIndex].
  Future<void> reorderStops(int oldIndex, int newIndex) {
    return _enqueue(() async {
      if (oldIndex < 0 || oldIndex >= _pinnedStops.length) return;
      final targetIndex = newIndex.clamp(0, _pinnedStops.length - 1);
      if (oldIndex == targetIndex) return;
      final item = _pinnedStops.removeAt(oldIndex);
      _pinnedStops.insert(targetIndex, item);
      _notify();
      await _persist();
    });
  }

  /// Toggles [route] in [pinnedRoutes], returning `true` if added.
  Future<bool> toggleRoute(BusRoute route) {
    return _enqueue(() async {
      final index = _pinnedRoutes.indexWhere(
        (item) => item.routeKey == route.key,
      );
      final bool added;
      if (index >= 0) {
        _pinnedRoutes.removeAt(index);
        added = false;
      } else {
        _pinnedRoutes.add(PinnedRoute.fromRoute(route));
        added = true;
      }
      _notify();
      await _persist();
      return added;
    });
  }

  /// Inserts [route] at clamped [index] if not already present.
  Future<void> insertRoute(int index, PinnedRoute route) {
    return _enqueue(() async {
      if (_pinnedRoutes.any((item) => item.key == route.key)) return;
      final target = index.clamp(0, _pinnedRoutes.length);
      _pinnedRoutes.insert(target, route);
      _notify();
      await _persist();
    });
  }

  /// Removes [route] from [pinnedRoutes] if present.
  Future<void> removeRoute(PinnedRoute route) {
    return _enqueue(() async {
      final index = _pinnedRoutes.indexWhere((item) => item.key == route.key);
      if (index < 0) return;
      _pinnedRoutes.removeAt(index);
      _notify();
      await _persist();
    });
  }

  /// Moves the pinned route at [oldIndex] to [newIndex], where [newIndex] is
  /// the destination index after removing the item at [oldIndex].
  Future<void> reorderRoutes(int oldIndex, int newIndex) {
    return _enqueue(() async {
      if (oldIndex < 0 || oldIndex >= _pinnedRoutes.length) return;
      final targetIndex = newIndex.clamp(0, _pinnedRoutes.length - 1);
      if (oldIndex == targetIndex) return;
      final item = _pinnedRoutes.removeAt(oldIndex);
      _pinnedRoutes.insert(targetIndex, item);
      _notify();
      await _persist();
    });
  }

  /// Sets and persists the Home tab stop-grouping mode.
  Future<void> setGroupBy(HomeGroupBy value) {
    return _enqueue(() async {
      if (_groupBy == value) return;
      _groupBy = value;
      _notify();
      await _persist();
    });
  }

  /// Clears all pinned stops and routes.
  Future<void> clearAll() {
    return _enqueue(() async {
      if (_pinnedStops.isEmpty && _pinnedRoutes.isEmpty) return;
      _pinnedStops.clear();
      _pinnedRoutes.clear();
      _notify();
      await _persist();
    });
  }

  /// Replaces all pinned stops and routes with deduplicated [stops] and [routes].
  Future<void> restoreAll(List<RouteStop> stops, List<PinnedRoute> routes) {
    return _enqueue(() async {
      final seenStopKeys = <String>{};
      final seenRouteKeys = <String>{};
      _pinnedStops
        ..clear()
        ..addAll([
          for (final stop in stops)
            if (seenStopKeys.add(stop.key)) stop,
        ]);
      _pinnedRoutes
        ..clear()
        ..addAll([
          for (final route in routes)
            if (seenRouteKeys.add(route.key)) route,
        ]);
      _notify();
      await _persist();
    });
  }

  Future<SharedPreferences> _getPreferences() async {
    return _preferences ??= await _preferencesProvider();
  }

  Future<void> _loadInternal() async {
    try {
      final SharedPreferences preferences;
      final String? raw;
      try {
        preferences = await _getPreferences();
        raw = preferences.getString(_storageKey);
      } on MissingPluginException catch (error) {
        _warning = '無法讀取本機主頁設定：${error.message ?? error}';
        _loaded = true;
        _notify();
        return;
      } on PlatformException catch (error) {
        _warning = '無法讀取本機主頁設定：${error.message ?? error.code}';
        _loaded = true;
        _notify();
        return;
      }

      if (raw != null) {
        try {
          final object = jsonObject(jsonDecode(raw));
          final decodedStops = jsonList(object['stops'])
              .map((value) => RouteStop.fromJson(jsonObject(value)))
              .toList();
          final decodedRoutes = jsonList(object['routes'])
              .map((value) => PinnedRoute.fromJson(jsonObject(value)))
              .toList();

          final seenStopKeys = <String>{};
          final seenRouteKeys = <String>{};
          _pinnedStops
            ..clear()
            ..addAll([
              for (final stop in decodedStops)
                if (seenStopKeys.add(stop.key)) stop,
            ]);
          _pinnedRoutes
            ..clear()
            ..addAll([
              for (final route in decodedRoutes)
                if (seenRouteKeys.add(route.key)) route,
            ]);
          _groupBy = HomeGroupBy.fromStorage(object['group_by']);
          _warning = null;
        } on FormatException catch (error) {
          debugPrint('已重設無效的主頁設定：${error.message}');
          _pinnedStops.clear();
          _pinnedRoutes.clear();
          _groupBy = HomeGroupBy.none;
          var resetWarning = '本機主頁設定已損壞並已重設。';
          try {
            await preferences.remove(_storageKey);
          } on MissingPluginException catch (removeError) {
            debugPrint('無法移除已損壞的主頁設定：${removeError.message ?? removeError}');
            resetWarning = '本機主頁設定已損壞，重設時無法移除舊資料。';
          } on PlatformException catch (removeError) {
            debugPrint(
              '無法移除已損壞的主頁設定：${removeError.message ?? removeError.code}',
            );
            resetWarning = '本機主頁設定已損壞，重設時無法移除舊資料。';
          }
          _warning = resetWarning;
        }
      }

      _loaded = true;
      _notify();
    } finally {
      _loadFuture = null;
    }
  }

  Future<void> _persist() {
    _saveDirty = true;
    return _saveLoop ??= _drainSaves();
  }

  Future<void> _drainSaves() async {
    try {
      while (_saveDirty) {
        _saveDirty = false;
        final payload = jsonEncode({
          'stops': _pinnedStops.map((stop) => stop.toJson()).toList(),
          'routes': _pinnedRoutes.map((route) => route.toJson()).toList(),
          'group_by': _groupBy.storageValue,
        });
        String? nextWarning;
        try {
          final preferences = await _getPreferences();
          final saved = await preferences.setString(_storageKey, payload);
          if (!saved) {
            nextWarning = '無法儲存主頁設定，重新開啟應用程式後變更可能會遺失。';
          }
        } on MissingPluginException catch (error) {
          nextWarning = '無法儲存主頁設定：${error.message ?? error}';
        } on PlatformException catch (error) {
          nextWarning = '無法儲存主頁設定：${error.message ?? error.code}';
        }
        if (_warning != nextWarning) {
          _warning = nextWarning;
          _notify();
        }
      }
    } finally {
      _saveLoop = null;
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
    super.dispose();
  }
}
