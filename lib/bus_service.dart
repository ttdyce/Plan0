import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Exception thrown when bus network, cache storage, or API decoding fails.
class BusDataException implements Exception {
  const BusDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Result returned from daily file-backed caches, optionally carrying a stale-data [warning].
class CachedData<T> {
  const CachedData({required this.data, required this.fetchedAt, this.warning});

  final T data;
  final DateTime fetchedAt;
  final String? warning;
}

Catalog _decodeCatalogFromNetwork(Uint8List routesBytes, Uint8List stopsBytes) {
  final routesJson = jsonDecode(utf8.decode(routesBytes));
  final stopsJson = jsonDecode(utf8.decode(stopsBytes));
  return Catalog(
    routes: dataList(routesJson, BusRoute.fromJson),
    stops: dataList(stopsJson, BusStop.fromJson),
  );
}

CachedData<Catalog> _decodeCachedCatalog(Uint8List bytes) {
  final object = jsonObject(jsonDecode(utf8.decode(bytes)));
  return CachedData(
    data: Catalog.fromJson(object['data']),
    fetchedAt: jsonDate(object['fetched_at']),
  );
}

Uint8List _encodeCachedCatalog(Catalog catalog, DateTime fetchedAt) {
  return utf8.encode(
    jsonEncode({
      'fetched_at': fetchedAt.toUtc().toIso8601String(),
      'data': catalog.toJson(),
    }),
  );
}

Future<Catalog> _decodeCatalogInIsolate(
  Uint8List routesBytes,
  Uint8List stopsBytes,
) {
  return Isolate.run(() => _decodeCatalogFromNetwork(routesBytes, stopsBytes));
}

Future<CachedData<Catalog>> _decodeCachedCatalogInIsolate(Uint8List bytes) {
  return Isolate.run(() => _decodeCachedCatalog(bytes));
}

Future<Uint8List> _encodeCachedCatalogInIsolate(
  Catalog catalog,
  DateTime fetchedAt,
) {
  return Isolate.run(() => _encodeCachedCatalog(catalog, fetchedAt));
}

Map<int, List<BusArrival>> _decodeRouteEtas(
  Uint8List bytes,
  String routeNumber,
  BusDirection direction,
  int serviceType,
) {
  final decoded = jsonDecode(utf8.decode(bytes));
  final grouped = <int, List<BusArrival>>{};
  for (final arrival in dataList(decoded, BusArrival.fromJson)) {
    if (arrival.number != routeNumber ||
        arrival.direction != direction ||
        arrival.serviceType != serviceType) {
      continue;
    }
    grouped.putIfAbsent(arrival.sequence, () => <BusArrival>[]).add(arrival);
  }
  return Map<int, List<BusArrival>>.unmodifiable(<int, List<BusArrival>>{
    for (final entry in grouped.entries)
      entry.key: List<BusArrival>.unmodifiable(
        (entry.value..sort((a, b) => a.etaSequence.compareTo(b.etaSequence)))
            .take(3),
      ),
  });
}

Future<Map<int, List<BusArrival>>> _decodeRouteEtasInIsolate(
  Uint8List bytes,
  String routeNumber,
  BusDirection direction,
  int serviceType,
) {
  return Isolate.run(
    () => _decodeRouteEtas(bytes, routeNumber, direction, serviceType),
  );
}

String _joinPath(String dir, String child) {
  if (dir.endsWith(Platform.pathSeparator) || dir.endsWith('/')) {
    return '$dir$child';
  }
  return '$dir${Platform.pathSeparator}$child';
}

/// KMB/LWB HTTP client with daily Hong Kong calendar file caching and live ETA queries.
///
/// Daily [Catalog] and [RouteStop] snapshots are stored under `<cacheDir>/plan0_v1/`
/// and refreshed once per Hong Kong calendar day unless forced; network or parse failures
/// fall back to an existing cached file with a warning instead of discarding usable data.
class BusService {
  BusService({
    http.Client? client,
    Future<Directory> Function()? cacheDirectory,
    DateTime Function()? now,
  }) : _client = client ?? http.Client(),
       _cacheDirectoryProvider = cacheDirectory ?? getApplicationCacheDirectory,
       now = now ?? DateTime.now;

  static const refreshInterval = Duration(seconds: 30);
  static const _cacheSubdir = 'plan0_v1';
  static int _writeCounter = 0;

  final http.Client _client;
  final Future<Directory> Function() _cacheDirectoryProvider;
  Directory? _cacheDir;
  Future<Directory>? _cacheDirFuture;
  final DateTime Function() now;

  /// Loads the route and stop [Catalog], using the daily file cache unless [forceRefresh] is `true`.
  Future<CachedData<Catalog>> loadCatalog({bool forceRefresh = false}) async {
    final result = await _cached<Catalog>(
      fileName: 'catalog.json',
      decodeCache: _decodeCachedCatalogInIsolate,
      encodeCache: _encodeCachedCatalogInIsolate,
      forceRefresh: forceRefresh,
      isCacheComplete: (catalog) =>
          catalog.stopsById.isEmpty ||
          catalog.stopsById.values.any((stop) => stop.hasLocation),
      fetch: () async {
        final responses = await Future.wait([
          _getBytes('route/'),
          _getBytes('stop/'),
        ], eagerError: true);
        try {
          return await _decodeCatalogInIsolate(responses[0], responses[1]);
        } on FormatException catch (error) {
          throw BusDataException('收到無效的巴士資料：${error.message}');
        }
      },
    );
    return result;
  }

  /// Loads ordered [RouteStop] entries for [route], using a per-route daily cache unless [forceRefresh] is `true`.
  Future<CachedData<List<RouteStop>>> loadRouteStops(
    BusRoute route, {
    bool forceRefresh = false,
  }) {
    final fileName = _routeStopsFileName(route);

    List<RouteStop> decodeList(Object? value) {
      final stops = jsonList(value)
          .map((value) => RouteStop.fromJson(jsonObject(value)))
          .toList();
      if (stops.any((stop) => stop.routeKey != route.key)) {
        throw const FormatException('站點清單與路線方向或班次不符');
      }
      stops.sort((a, b) => a.sequence.compareTo(b.sequence));
      return stops;
    }

    return _cached<List<RouteStop>>(
      fileName: fileName,
      decodeCache: (bytes) {
        final object = jsonObject(jsonDecode(utf8.decode(bytes)));
        return CachedData(
          data: decodeList(object['data']),
          fetchedAt: jsonDate(object['fetched_at']),
        );
      },
      encodeCache: (stops, fetchedAt) {
        return utf8.encode(
          jsonEncode({
            'fetched_at': fetchedAt.toUtc().toIso8601String(),
            'data': stops.map((stop) => stop.toJson()).toList(),
          }),
        );
      },
      forceRefresh: forceRefresh,
      fetch: () => _get(
        'route-stop/${route.number}/${route.direction.apiName}/${route.serviceType}',
        (response) => decodeList(jsonObject(response)['data']),
      ),
    );
  }

  /// Fetches up to three upcoming [BusArrival] predictions for [stop], bypassing HTTP caches.
  Future<List<BusArrival>> fetchEtas(RouteStop stop) {
    return _get('eta/${stop.stopId}/${stop.number}/${stop.serviceType}', (
      response,
    ) {
      final arrivals = dataList(
        response,
        BusArrival.fromJson,
      ).where((arrival) => arrival.matches(stop)).toList();
      arrivals.sort((a, b) => a.etaSequence.compareTo(b.etaSequence));
      return arrivals.take(3).toList();
    }, bypassCache: true);
  }

  /// Fetches live [BusArrival] predictions for all routes serving [stopId], bypassing HTTP caches.
  Future<List<BusArrival>> fetchStopEtas(String stopId) {
    if (!stopIdPattern.hasMatch(stopId)) {
      throw ArgumentError.value(stopId, 'stopId', '無效的巴士站編號');
    }
    return _get(
      'stop-eta/$stopId',
      (response) => dataList(response, BusArrival.fromJson),
      bypassCache: true,
    );
  }

  /// Fetches up to three upcoming [BusArrival] predictions per stop for [route], bypassing HTTP caches.
  Future<Map<int, List<BusArrival>>> fetchRouteEtas(BusRoute route) {
    _validateRoute(route);
    return _fetchRouteEtas(route);
  }

  Future<Map<int, List<BusArrival>>> _fetchRouteEtas(BusRoute route) async {
    final bytes = await _getBytes(
      'route-eta/${route.number}/${route.serviceType}',
      bypassCache: true,
    );
    try {
      return await _decodeRouteEtasInIsolate(
        bytes,
        route.number,
        route.direction,
        route.serviceType,
      );
    } on FormatException catch (error) {
      throw BusDataException('收到無效的巴士資料：${error.message}');
    }
  }

  void _validateRoute(BusRoute route) {
    if (!routeNumberPattern.hasMatch(route.number)) {
      throw ArgumentError.value(route.number, 'route.number', '無效的路線編號');
    }
    if (route.serviceType <= 0) {
      throw ArgumentError.value(
        route.serviceType,
        'route.serviceType',
        '無效的班次類別',
      );
    }
  }

  String _routeStopsFileName(BusRoute route) {
    _validateRoute(route);
    return 'stops_${route.number}_${route.direction.code}_${route.serviceType}.json';
  }

  Future<Uint8List> _getBytes(String path, {bool bypassCache = false}) async {
    // The API's five-minute HTTP cache must not outlive the 30-second ETA refresh.
    final uri = Uri.https(
      'data.etabus.gov.hk',
      '/v1/transport/kmb/$path',
      bypassCache ? {'t': now().microsecondsSinceEpoch.toString()} : null,
    );
    try {
      final response = await _client
          .get(uri)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw BusDataException('巴士資料服務回應錯誤（HTTP ${response.statusCode}）');
      }
      return response.bodyBytes;
    } on http.ClientException {
      throw const BusDataException('未能連線至巴士資料服務，請檢查網絡連線。');
    } on TimeoutException {
      throw const BusDataException('連線逾時，請稍後重試。');
    }
  }

  Future<T> _get<T>(
    String path,
    T Function(Object?) decode, {
    bool bypassCache = false,
  }) async {
    final bytes = await _getBytes(path, bypassCache: bypassCache);
    try {
      return decode(jsonDecode(utf8.decode(bytes)));
    } on FormatException catch (error) {
      throw BusDataException('收到無效的巴士資料：${error.message}');
    }
  }

  Future<Directory> _resolveCacheDir() {
    final existing = _cacheDir;
    if (existing != null) return Future.value(existing);
    return _cacheDirFuture ??= _resolveCacheDirInternal();
  }

  Future<Directory> _resolveCacheDirInternal() async {
    try {
      final baseDir = await _cacheDirectoryProvider();
      return _cacheDir = Directory(_joinPath(baseDir.path, _cacheSubdir));
    } on MissingPlatformDirectoryException catch (error) {
      throw BusDataException('無法開啟本機快取：${error.message}');
    } on MissingPluginException catch (error) {
      throw BusDataException('無法開啟本機快取：${error.message ?? error}');
    } on PlatformException catch (error) {
      throw BusDataException('無法開啟本機快取：${error.message ?? error.code}');
    } on FileSystemException catch (error) {
      throw BusDataException('無法開啟本機快取：${error.message}');
    } finally {
      _cacheDirFuture = null;
    }
  }

  Future<CachedData<T>?> _readCached<T>({
    required File file,
    required String fileName,
    required FutureOr<CachedData<T>> Function(Uint8List) decodeCache,
    required bool rethrowDeleteFailure,
  }) async {
    final Uint8List rawBytes;
    try {
      rawBytes = await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    } on FileSystemException catch (error) {
      debugPrint('無法讀取本機快取（$fileName）：${error.message}');
      return null;
    }

    try {
      return await decodeCache(rawBytes);
    } on FormatException catch (error) {
      debugPrint('已捨棄無效的巴士快取（$fileName）：${error.message}');
      try {
        await file.delete();
      } on PathNotFoundException {
        // Already deleted by a concurrent load.
      } on FileSystemException catch (deleteError) {
        if (rethrowDeleteFailure) {
          throw const BusDataException('無法移除已損壞的本機快取。');
        }
        debugPrint('無法移除已損壞的本機快取（$fileName）：${deleteError.message}');
      }
      return null;
    }
  }

  Future<CachedData<T>> _cached<T>({
    required String fileName,
    required FutureOr<CachedData<T>> Function(Uint8List) decodeCache,
    required FutureOr<Uint8List> Function(T, DateTime) encodeCache,
    required Future<T> Function() fetch,
    required bool forceRefresh,
    bool Function(T data)? isCacheComplete,
  }) async {
    final cacheDir = await _resolveCacheDir();
    final file = File(_joinPath(cacheDir.path, fileName));

    CachedData<T>? cached;
    if (!forceRefresh) {
      cached = await _readCached<T>(
        file: file,
        fileName: fileName,
        decodeCache: decodeCache,
        rethrowDeleteFailure: true,
      );
      final currentTime = now();
      if (cached != null &&
          !cached.fetchedAt.isAfter(currentTime) &&
          _sameHongKongDay(cached.fetchedAt, currentTime) &&
          (isCacheComplete == null || isCacheComplete(cached.data))) {
        return cached;
      }
    }

    final T data;
    try {
      data = await fetch();
    } on BusDataException catch (error) {
      if (forceRefresh) {
        cached = await _readCached<T>(
          file: file,
          fileName: fileName,
          decodeCache: decodeCache,
          rethrowDeleteFailure: false,
        );
      }
      if (cached == null) rethrow;
      return CachedData(
        data: cached.data,
        fetchedAt: cached.fetchedAt,
        warning:
            '未能更新資料，顯示 ${formatHongKongTime(cached.fetchedAt)} 的快取。\n$error',
      );
    }

    final fetchedAt = now();
    final Uint8List encoded;
    try {
      encoded = await encodeCache(data, fetchedAt);
    } catch (error) {
      return CachedData(
        data: data,
        fetchedAt: fetchedAt,
        warning: '已取得最新資料，但無法儲存本機快取：$error',
      );
    }

    final tempFile = File('${file.path}.$pid.${_writeCounter++}.tmp');
    try {
      await cacheDir.create(recursive: true);
      await tempFile.writeAsBytes(encoded, flush: true);
      await tempFile.rename(file.path);
    } on FileSystemException catch (error) {
      try {
        await tempFile.delete();
      } on FileSystemException {
        // Ignore cleanup failures if the temp file was never created.
      }
      return CachedData(
        data: data,
        fetchedAt: fetchedAt,
        warning: '已取得最新資料，但無法儲存本機快取：${error.message}',
      );
    }

    return CachedData(data: data, fetchedAt: fetchedAt);
  }

  bool _sameHongKongDay(DateTime first, DateTime second) {
    final a = hongKongTime(first);
    final b = hongKongTime(second);
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Closes the underlying HTTP client.
  void close() => _client.close();
}
