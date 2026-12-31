import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class _MutableCollection {
  _MutableCollection({
    required this.id,
    required this.name,
    List<RouteStop>? stops,
    List<PinnedRoute>? routes,
    this.groupBy = HomeGroupBy.none,
  }) : stops = stops ?? <RouteStop>[],
       routes = routes ?? <PinnedRoute>[];

  final String id;
  String name;
  final List<RouteStop> stops;
  final List<PinnedRoute> routes;
  HomeGroupBy groupBy;

  BookmarkCollection toSnapshot() => BookmarkCollection(
    id: id,
    name: name,
    stops: stops,
    routes: routes,
    groupBy: groupBy,
  );
}

/// Persisted store of bookmarked collections of [RouteStop] and [PinnedRoute] entries.
///
/// Collections are stored under `plan0.v1.home_customization` in
/// `SharedPreferences`. Top-level getters and mutation methods operate on the
/// built-in [BookmarkCollection.homeId] collection for backward compatibility.
/// Mutations wait for initial [load] completion and execute sequentially so
/// pre-load operations cannot overwrite saved bookmarks.
class HomeStore extends ChangeNotifier {
  HomeStore({
    this._preferences,
    Future<SharedPreferences> Function()? preferencesProvider,
  }) : _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance {
    _resetCollections();
  }

  static const _storageKey = 'plan0.v1.home_customization';
  static const int maxSearchHistoryRoutes = 20;

  SharedPreferences? _preferences;
  final Future<SharedPreferences> Function() _preferencesProvider;
  final Map<String, _MutableCollection> _collections =
      <String, _MutableCollection>{};
  bool _loaded = false;
  bool _disposed = false;
  String? _warning;
  Future<void>? _loadFuture;
  Future<void> _mutationChain = Future<void>.value();
  Future<void>? _saveLoop;
  bool _saveDirty = false;

  void _resetCollections() {
    _collections
      ..clear()
      ..[BookmarkCollection.homeId] = _MutableCollection(
        id: BookmarkCollection.homeId,
        name: BookmarkCollection.homeName,
      )
      ..[BookmarkCollection.searchHistoryId] = _MutableCollection(
        id: BookmarkCollection.searchHistoryId,
        name: BookmarkCollection.searchHistoryName,
      );
  }

  _MutableCollection get _home =>
      _collectionOrCreate(BookmarkCollection.homeId);

  _MutableCollection _collectionOrCreate(String id, {String? defaultName}) {
    return _collections.putIfAbsent(
      id,
      () => _MutableCollection(
        id: id,
        name:
            defaultName ??
            switch (id) {
              BookmarkCollection.homeId => BookmarkCollection.homeName,
              BookmarkCollection.searchHistoryId =>
                BookmarkCollection.searchHistoryName,
              _ => id,
            },
      ),
    );
  }

  bool get loaded => _loaded;

  List<BookmarkCollection> get collections =>
      List.unmodifiable(_collections.values.map((c) => c.toSnapshot()));

  BookmarkCollection get homeCollection => _home.toSnapshot();

  BookmarkCollection get searchHistoryCollection => _collectionOrCreate(
    BookmarkCollection.searchHistoryId,
    defaultName: BookmarkCollection.searchHistoryName,
  ).toSnapshot();

  BookmarkCollection? collectionById(String id) =>
      _collections[id]?.toSnapshot();

  List<RouteStop> get pinnedStops => List.unmodifiable(_home.stops);
  List<PinnedRoute> get pinnedRoutes => List.unmodifiable(_home.routes);
  HomeGroupBy get groupBy => _home.groupBy;
  bool get isEmpty => _home.stops.isEmpty && _home.routes.isEmpty;
  String? get warning => _warning;

  bool isStopPinned(RouteStop stop) {
    return _home.stops.any((item) => item.key == stop.key);
  }

  bool isRoutePinned(BusRoute route) {
    return _home.routes.any((item) => item.routeKey == route.key);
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

  /// Toggles [stop] in the collection with [collectionId], returning `true` if added.
  Future<bool> toggleStopInCollection(String collectionId, RouteStop stop) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      final index = collection.stops.indexWhere((item) => item.key == stop.key);
      final bool added;
      if (index >= 0) {
        collection.stops.removeAt(index);
        added = false;
      } else {
        collection.stops.add(stop);
        added = true;
      }
      _notify();
      await _persist();
      return added;
    });
  }

  /// Inserts [stop] at clamped [index] in [collectionId] if not already present.
  Future<void> insertStopInCollection(
    String collectionId,
    int index,
    RouteStop stop,
  ) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      if (collection.stops.any((item) => item.key == stop.key)) return;
      final target = index.clamp(0, collection.stops.length);
      collection.stops.insert(target, stop);
      _notify();
      await _persist();
    });
  }

  /// Removes [stop] from [collectionId] if present.
  Future<void> removeStopFromCollection(String collectionId, RouteStop stop) {
    return _enqueue(() async {
      final collection = _collections[collectionId];
      if (collection == null) return;
      final index = collection.stops.indexWhere((item) => item.key == stop.key);
      if (index < 0) return;
      collection.stops.removeAt(index);
      _notify();
      await _persist();
    });
  }

  /// Moves the stop at [oldIndex] to [newIndex] in [collectionId], where
  /// [newIndex] is the destination index after removing the item at [oldIndex].
  Future<void> reorderStopsInCollection(
    String collectionId,
    int oldIndex,
    int newIndex,
  ) {
    return _enqueue(() async {
      final collection = _collections[collectionId];
      if (collection == null) return;
      if (oldIndex < 0 || oldIndex >= collection.stops.length) return;
      final targetIndex = newIndex.clamp(0, collection.stops.length - 1);
      if (oldIndex == targetIndex) return;
      final item = collection.stops.removeAt(oldIndex);
      collection.stops.insert(targetIndex, item);
      _notify();
      await _persist();
    });
  }

  /// Toggles [route] in the collection with [collectionId], returning `true` if added.
  Future<bool> toggleRouteInCollection(String collectionId, BusRoute route) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      final index = collection.routes.indexWhere(
        (item) => item.routeKey == route.key,
      );
      final bool added;
      if (index >= 0) {
        collection.routes.removeAt(index);
        added = false;
      } else {
        collection.routes.add(PinnedRoute.fromRoute(route));
        added = true;
      }
      _notify();
      await _persist();
      return added;
    });
  }

  /// Inserts [route] at clamped [index] in [collectionId] if not already present.
  Future<void> insertRouteInCollection(
    String collectionId,
    int index,
    PinnedRoute route,
  ) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      if (collection.routes.any((item) => item.key == route.key)) return;
      final target = index.clamp(0, collection.routes.length);
      collection.routes.insert(target, route);
      _notify();
      await _persist();
    });
  }

  /// Removes [route] from [collectionId] if present.
  Future<void> removeRouteFromCollection(
    String collectionId,
    PinnedRoute route,
  ) {
    return _enqueue(() async {
      final collection = _collections[collectionId];
      if (collection == null) return;
      final index = collection.routes.indexWhere(
        (item) => item.key == route.key,
      );
      if (index < 0) return;
      collection.routes.removeAt(index);
      _notify();
      await _persist();
    });
  }

  /// Moves the route at [oldIndex] to [newIndex] in [collectionId], where
  /// [newIndex] is the destination index after removing the item at [oldIndex].
  Future<void> reorderRoutesInCollection(
    String collectionId,
    int oldIndex,
    int newIndex,
  ) {
    return _enqueue(() async {
      final collection = _collections[collectionId];
      if (collection == null) return;
      if (oldIndex < 0 || oldIndex >= collection.routes.length) return;
      final targetIndex = newIndex.clamp(0, collection.routes.length - 1);
      if (oldIndex == targetIndex) return;
      final item = collection.routes.removeAt(oldIndex);
      collection.routes.insert(targetIndex, item);
      _notify();
      await _persist();
    });
  }

  /// Records [route] at the front of [collectionId], deduplicating any existing
  /// entry and optionally trimming to [maxItems].
  Future<void> recordRouteInCollection(
    String collectionId,
    BusRoute route, {
    int? maxItems,
  }) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      final pinned = PinnedRoute.fromRoute(route);
      collection.routes.removeWhere((item) => item.key == pinned.key);
      collection.routes.insert(0, pinned);
      if (maxItems != null &&
          maxItems >= 0 &&
          collection.routes.length > maxItems) {
        collection.routes.removeRange(maxItems, collection.routes.length);
      }
      _notify();
      await _persist();
    });
  }

  /// Records [route] at the front of the built-in search history collection.
  Future<void> recordSearchHistoryRoute(BusRoute route) {
    return recordRouteInCollection(
      BookmarkCollection.searchHistoryId,
      route,
      maxItems: maxSearchHistoryRoutes,
    );
  }

  /// Sets and persists the stop-grouping mode for [collectionId].
  Future<void> setCollectionGroupBy(String collectionId, HomeGroupBy value) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      if (collection.groupBy == value) return;
      collection.groupBy = value;
      _notify();
      await _persist();
    });
  }

  /// Clears all stops and routes in [collectionId].
  Future<void> clearCollection(String collectionId) {
    return _enqueue(() async {
      final collection = _collections[collectionId];
      if (collection == null) return;
      if (collection.stops.isEmpty && collection.routes.isEmpty) return;
      collection.stops.clear();
      collection.routes.clear();
      _notify();
      await _persist();
    });
  }

  /// Replaces all stops and routes in [collectionId] with deduplicated entries.
  Future<void> restoreCollection(
    String collectionId,
    List<RouteStop> stops,
    List<PinnedRoute> routes,
  ) {
    return _enqueue(() async {
      final collection = _collectionOrCreate(collectionId);
      final seenStopKeys = <String>{};
      final seenRouteKeys = <String>{};
      collection.stops
        ..clear()
        ..addAll([
          for (final stop in stops)
            if (seenStopKeys.add(stop.key)) stop,
        ]);
      collection.routes
        ..clear()
        ..addAll([
          for (final route in routes)
            if (seenRouteKeys.add(route.key)) route,
        ]);
      _notify();
      await _persist();
    });
  }

  /// Toggles [stop] in [pinnedStops], returning `true` if added.
  Future<bool> toggleStop(RouteStop stop) =>
      toggleStopInCollection(BookmarkCollection.homeId, stop);

  /// Inserts [stop] at clamped [index] if not already present.
  Future<void> insertStop(int index, RouteStop stop) =>
      insertStopInCollection(BookmarkCollection.homeId, index, stop);

  /// Removes [stop] from [pinnedStops] if present.
  Future<void> removeStop(RouteStop stop) =>
      removeStopFromCollection(BookmarkCollection.homeId, stop);

  /// Moves the pinned stop at [oldIndex] to [newIndex], where [newIndex] is
  /// the destination index after removing the item at [oldIndex].
  Future<void> reorderStops(int oldIndex, int newIndex) =>
      reorderStopsInCollection(BookmarkCollection.homeId, oldIndex, newIndex);

  /// Toggles [route] in [pinnedRoutes], returning `true` if added.
  Future<bool> toggleRoute(BusRoute route) =>
      toggleRouteInCollection(BookmarkCollection.homeId, route);

  /// Inserts [route] at clamped [index] if not already present.
  Future<void> insertRoute(int index, PinnedRoute route) =>
      insertRouteInCollection(BookmarkCollection.homeId, index, route);

  /// Removes [route] from [pinnedRoutes] if present.
  Future<void> removeRoute(PinnedRoute route) =>
      removeRouteFromCollection(BookmarkCollection.homeId, route);

  /// Moves the pinned route at [oldIndex] to [newIndex], where [newIndex] is
  /// the destination index after removing the item at [oldIndex].
  Future<void> reorderRoutes(int oldIndex, int newIndex) =>
      reorderRoutesInCollection(BookmarkCollection.homeId, oldIndex, newIndex);

  /// Sets and persists the Home tab stop-grouping mode.
  Future<void> setGroupBy(HomeGroupBy value) =>
      setCollectionGroupBy(BookmarkCollection.homeId, value);

  /// Clears all pinned stops and routes.
  Future<void> clearAll() => clearCollection(BookmarkCollection.homeId);

  /// Replaces all pinned stops and routes with deduplicated [stops] and [routes].
  Future<void> restoreAll(List<RouteStop> stops, List<PinnedRoute> routes) =>
      restoreCollection(BookmarkCollection.homeId, stops, routes);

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
          _resetCollections();

          var loadedHomeFromCollections = false;
          if (object['collections'] case final Object rawCollections) {
            for (final value in jsonList(rawCollections)) {
              final decoded = BookmarkCollection.fromJson(jsonObject(value));
              _collections[decoded.id] = _MutableCollection(
                id: decoded.id,
                name: decoded.name,
                stops: List<RouteStop>.of(decoded.stops),
                routes: List<PinnedRoute>.of(decoded.routes),
                groupBy: decoded.groupBy,
              );
              if (decoded.id == BookmarkCollection.homeId) {
                loadedHomeFromCollections = true;
              }
            }
          }

          if (!loadedHomeFromCollections) {
            final decodedStops = jsonList(object['stops'])
                .map((value) => RouteStop.fromJson(jsonObject(value)))
                .toList();
            final decodedRoutes = jsonList(object['routes'])
                .map((value) => PinnedRoute.fromJson(jsonObject(value)))
                .toList();

            final seenStopKeys = <String>{};
            final seenRouteKeys = <String>{};
            final home = _home;
            home.stops
              ..clear()
              ..addAll([
                for (final stop in decodedStops)
                  if (seenStopKeys.add(stop.key)) stop,
              ]);
            home.routes
              ..clear()
              ..addAll([
                for (final route in decodedRoutes)
                  if (seenRouteKeys.add(route.key)) route,
              ]);
            home.groupBy = HomeGroupBy.fromStorage(object['group_by']);
          }

          _collectionOrCreate(
            BookmarkCollection.searchHistoryId,
            defaultName: BookmarkCollection.searchHistoryName,
          );
          _warning = null;
        } on FormatException catch (error) {
          debugPrint('已重設無效的主頁設定：${error.message}');
          _resetCollections();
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
        final home = _home;
        final payload = jsonEncode({
          'stops': home.stops.map((stop) => stop.toJson()).toList(),
          'routes': home.routes.map((route) => route.toJson()).toList(),
          'group_by': home.groupBy.storageValue,
          'collections': [
            for (final collection in _collections.values)
              collection.toSnapshot().toJson(),
          ],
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
