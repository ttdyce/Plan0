import 'dart:math' as math;

/// JSON object payload decoded from the KMB API or local caches.
typedef JsonObject = Map<String, Object?>;

/// Canonical identifier for a directional bus route variant.
typedef RouteKey = ({String number, BusDirection direction, int serviceType});

/// Validation pattern for KMB/LWB route numbers (uppercase ASCII letters and digits).
final RegExp routeNumberPattern = RegExp(r'^[A-Z0-9]+$');

/// Validation pattern for KMB/LWB 16-character hexadecimal bus stop IDs.
final RegExp stopIdPattern = RegExp(r'^[A-F0-9]{16}$');

JsonObject jsonObject(Object? value) {
  if (value case Map<String, Object?> object) return object;
  throw const FormatException('預期收到 JSON 物件');
}

List<Object?> jsonList(Object? value) {
  if (value case List<Object?> list) return list;
  throw const FormatException('預期收到 JSON 清單');
}

String jsonString(JsonObject object, String key) {
  if (object[key] case String value when value.trim().isNotEmpty) return value;
  throw FormatException('缺少或無效的欄位：$key');
}

String _optionalString(JsonObject object, String key) {
  return switch (object[key]) {
    null => '',
    String value => value,
    _ => throw FormatException('無效的文字欄位：$key'),
  };
}

int _positiveInt(JsonObject object, String key) {
  final value = switch (object[key]) {
    int value => value,
    String value => int.tryParse(value),
    _ => null,
  };
  if (value != null && value > 0) return value;
  throw FormatException('無效的正整數欄位：$key');
}

String _routeNumber(JsonObject object) {
  final number = jsonString(object, 'route');
  if (routeNumberPattern.hasMatch(number)) return number;
  throw const FormatException('無效的路線編號');
}

String _stopId(JsonObject object) {
  final id = jsonString(object, 'stop');
  if (stopIdPattern.hasMatch(id)) return id;
  throw const FormatException('無效的巴士站編號');
}

double? _optionalCoordinate(
  JsonObject object,
  String key, {
  required double min,
  required double max,
}) {
  final raw = object[key];
  if (raw == null) return null;
  final parsed = switch (raw) {
    num value => value.toDouble(),
    String value => double.tryParse(value.trim()),
    _ => null,
  };
  if (parsed != null && parsed.isFinite && parsed >= min && parsed <= max) {
    return parsed;
  }
  throw FormatException('無效的座標欄位：$key');
}

DateTime jsonDate(Object? value) {
  if (value case String text) {
    final date = DateTime.tryParse(text);
    if (date != null) return date;
  }
  throw const FormatException('無效的日期時間');
}

List<T> dataList<T>(Object? response, T Function(JsonObject) decode) {
  return jsonList(jsonObject(response)['data'])
      .map((value) => decode(jsonObject(value)))
      .toList();
}

DateTime hongKongTime(DateTime date) {
  return date.toUtc().add(const Duration(hours: 8));
}

String formatHongKongTime(DateTime date) {
  final time = hongKongTime(date);
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${twoDigits(time.month)}-${twoDigits(time.day)} '
      '${twoDigits(time.hour)}:${twoDigits(time.minute)}';
}

/// Travel direction of a bus route (`O` outbound or `I` inbound).
enum BusDirection {
  outbound('O', '去程', 'outbound'),
  inbound('I', '回程', 'inbound');

  const BusDirection(this.code, this.label, this.apiName);

  final String code;
  final String label;
  final String apiName;

  BusDirection get opposite => switch (this) {
    outbound => inbound,
    inbound => outbound,
  };

  static BusDirection fromJson(Object? value) {
    return switch (value) {
      'O' => outbound,
      'I' => inbound,
      _ => throw const FormatException('無效的路線方向'),
    };
  }
}

/// Directional bus route metadata returned by the KMB route API.
///
/// Uniquely identified within a [Catalog] by [key].
class BusRoute {
  const BusRoute({
    required this.number,
    required this.direction,
    required this.serviceType,
    required this.origin,
    required this.destination,
  });

  final String number;
  final BusDirection direction;
  final int serviceType;
  final String origin;
  final String destination;

  RouteKey get key =>
      (number: number, direction: direction, serviceType: serviceType);

  String get serviceLabel => serviceType == 1 ? '正常班次' : '特別班次 $serviceType';

  factory BusRoute.fromJson(JsonObject object) {
    return BusRoute(
      number: _routeNumber(object),
      direction: BusDirection.fromJson(object['bound']),
      serviceType: _positiveInt(object, 'service_type'),
      origin: jsonString(object, 'orig_tc'),
      destination: jsonString(object, 'dest_tc'),
    );
  }

  JsonObject toJson() => {
    'route': number,
    'bound': direction.code,
    'service_type': serviceType,
    'orig_tc': origin,
    'dest_tc': destination,
  };
}

/// Bus stop metadata with optional WGS84 coordinates and trailing pole code extraction.
///
/// [name] retains the raw `name_tc` value for JSON round-trips; [displayName]
/// and [stopCode] split out a trailing parenthesized pole code via [splitStopName].
class BusStop {
  const BusStop({
    required this.id,
    required this.name,
    this.latitude,
    this.longitude,
  });

  static final _trailingStopCode = RegExp(
    r'\s*\(([A-Z]{2,}[0-9]{2,}[A-Z0-9]*)\)\s*$',
  );

  final String id;
  final String name;
  final double? latitude;
  final double? longitude;

  bool get hasLocation => latitude != null && longitude != null;

  static ({String name, String? code}) splitStopName(String rawName) {
    final match = _trailingStopCode.firstMatch(rawName);
    if (match == null) return (name: rawName, code: null);
    final stripped = rawName.substring(0, match.start).trimRight();
    if (stripped.isEmpty) return (name: rawName, code: null);
    return (name: stripped, code: match.group(1));
  }

  String get displayName => splitStopName(name).name;
  String? get stopCode => splitStopName(name).code;

  factory BusStop.fromJson(JsonObject object) {
    final latitude = _optionalCoordinate(object, 'lat', min: -90, max: 90);
    final longitude = _optionalCoordinate(object, 'long', min: -180, max: 180);
    if ((latitude == null) != (longitude == null)) {
      throw const FormatException('巴士站座標不完整');
    }
    return BusStop(
      id: _stopId(object),
      name: jsonString(object, 'name_tc'),
      latitude: latitude,
      longitude: longitude,
    );
  }

  JsonObject toJson() => {
    'stop': id,
    'name_tc': name,
    if (latitude case final double lat) 'lat': lat,
    if (longitude case final double lon) 'long': lon,
  };
}

/// Ordered stop entry belonging to a specific directional [BusRoute].
///
/// Uniquely identified across routes and sequences by [key].
class RouteStop {
  const RouteStop({
    required this.number,
    required this.direction,
    required this.serviceType,
    required this.sequence,
    required this.stopId,
  });

  final String number;
  final BusDirection direction;
  final int serviceType;
  final int sequence;
  final String stopId;

  RouteKey get routeKey =>
      (number: number, direction: direction, serviceType: serviceType);

  String get key => '$number:${direction.code}:$serviceType:$sequence:$stopId';

  factory RouteStop.fromJson(JsonObject object) {
    return RouteStop(
      number: _routeNumber(object),
      direction: BusDirection.fromJson(object['bound']),
      serviceType: _positiveInt(object, 'service_type'),
      sequence: _positiveInt(object, 'seq'),
      stopId: _stopId(object),
    );
  }

  JsonObject toJson() => {
    'route': number,
    'bound': direction.code,
    'service_type': serviceType,
    'seq': sequence,
    'stop': stopId,
  };
}

/// Live or scheduled ETA prediction for a [RouteStop].
class BusArrival {
  const BusArrival({
    required this.number,
    required this.direction,
    required this.serviceType,
    required this.sequence,
    required this.etaSequence,
    required this.company,
    required this.eta,
    required this.remark,
  });

  final String number;
  final BusDirection direction;
  final int serviceType;
  final int sequence;
  final int etaSequence;
  final String company;
  final DateTime? eta;
  final String remark;

  factory BusArrival.fromJson(JsonObject object) {
    return BusArrival(
      number: _routeNumber(object),
      direction: BusDirection.fromJson(object['dir']),
      serviceType: _positiveInt(object, 'service_type'),
      sequence: _positiveInt(object, 'seq'),
      etaSequence: _positiveInt(object, 'eta_seq'),
      company: jsonString(object, 'co'),
      eta: object['eta'] == null ? null : jsonDate(object['eta']),
      remark: _optionalString(object, 'rmk_tc'),
    );
  }

  bool matches(RouteStop stop) {
    return number == stop.number &&
        direction == stop.direction &&
        serviceType == stop.serviceType &&
        sequence == stop.sequence;
  }

  int? minutesUntil(DateTime now) {
    final arrival = eta;
    if (arrival == null) return null;
    final minutes = arrival.difference(now).inSeconds ~/ 60;
    return minutes < 0 ? 0 : minutes;
  }
}

({int start, int end}) _normalizeSelection(
  String text,
  int? selectionStart,
  int? selectionEnd,
) {
  if (selectionStart == null ||
      selectionStart < 0 ||
      (selectionEnd != null && selectionEnd < 0)) {
    return (start: text.length, end: text.length);
  }
  final rawStart = selectionStart.clamp(0, text.length).toInt();
  final rawEnd = selectionEnd == null
      ? rawStart
      : selectionEnd.clamp(0, text.length).toInt();
  return rawStart <= rawEnd
      ? (start: rawStart, end: rawEnd)
      : (start: rawEnd, end: rawStart);
}

/// Inserts [insertion] at the normalized selection in [text].
///
/// Out-of-bounds selections are clamped to `[0, text.length]`; `null` or
/// negative selections default to appending at the end of [text].
({String text, int offset}) insertRouteSearchText(
  String text,
  String insertion, {
  int? selectionStart,
  int? selectionEnd,
}) {
  final (:start, :end) = _normalizeSelection(
    text,
    selectionStart,
    selectionEnd,
  );
  final updated = text.replaceRange(start, end, insertion);
  return (text: updated, offset: start + insertion.length);
}

/// Deletes the selected range or preceding character in [text].
///
/// Returns `null` when both selection bounds resolve to offset `0`.
({String text, int offset})? backspaceRouteSearchText(
  String text, {
  int? selectionStart,
  int? selectionEnd,
}) {
  final (:start, :end) = _normalizeSelection(
    text,
    selectionStart,
    selectionEnd,
  );
  if (start == 0 && end == 0) return null;
  final deleteFrom = start == end ? start - 1 : start;
  return (text: text.replaceRange(deleteFrom, end, ''), offset: deleteFrom);
}

/// Immutable snapshot of all KMB/LWB routes and stops indexed for lookup and search.
class Catalog {
  Catalog({required List<BusRoute> routes, required Iterable<BusStop> stops})
    : routes = List.unmodifiable(routes),
      routesByKey = Map.unmodifiable({
        for (final route in routes) route.key: route,
      }),
      stopsById = Map.unmodifiable({for (final stop in stops) stop.id: stop});

  final List<BusRoute> routes;
  final Map<RouteKey, BusRoute> routesByKey;
  final Map<String, BusStop> stopsById;

  factory Catalog.fromJson(Object? value) {
    final object = jsonObject(value);
    return Catalog(
      routes: jsonList(object['routes'])
          .map((value) => BusRoute.fromJson(jsonObject(value)))
          .toList(),
      stops: jsonList(object['stops'])
          .map((value) => BusStop.fromJson(jsonObject(value))),
    );
  }

  JsonObject toJson() => {
    'routes': routes.map((route) => route.toJson()).toList(),
    'stops': stopsById.values.map((stop) => stop.toJson()).toList(),
  };

  List<BusRoute> search(String text) {
    final prefix = text.trim().toUpperCase();
    return routes.where((route) => route.number.startsWith(prefix)).toList();
  }

  /// Returns the opposite-direction [BusRoute] matching [route]'s number and
  /// service type, or `null` if no opposite direction exists (e.g. circular or
  /// one-way routes).
  BusRoute? oppositeRoute(BusRoute route) {
    return routesByKey[(
      number: route.number,
      direction: route.direction.opposite,
      serviceType: route.serviceType,
    )];
  }

  /// Finds the closest stops with coordinates within [radiusMeters], sorted by distance.
  List<NearbyStop> nearbyStops({
    required double latitude,
    required double longitude,
    double radiusMeters = 400,
    int limit = 10,
  }) {
    if (limit <= 0 || radiusMeters < 0) return const [];
    final candidates = <NearbyStop>[];
    for (final stop in stopsById.values) {
      final stopLat = stop.latitude;
      final stopLon = stop.longitude;
      if (stopLat == null || stopLon == null) continue;
      final meters = distanceMeters(latitude, longitude, stopLat, stopLon);
      if (meters <= radiusMeters) {
        candidates.add(NearbyStop(stop: stop, distanceMeters: meters));
      }
    }
    candidates.sort((a, b) {
      final byDistance = a.distanceMeters.compareTo(b.distanceMeters);
      if (byDistance != 0) return byDistance;
      return a.stop.id.compareTo(b.stop.id);
    });
    return candidates.take(limit).toList();
  }

  /// Computes digits and letters that can still match at least one route if
  /// inserted at the normalized selection in [text].
  ({Set<String> digits, Set<String> letters}) validNextCharacters(
    String text, {
    int? selectionStart,
    int? selectionEnd,
  }) {
    final (:start, :end) = _normalizeSelection(
      text,
      selectionStart,
      selectionEnd,
    );

    final prefix = text.substring(0, start).trimLeft().toUpperCase();
    final suffix = text.substring(end).trimRight().toUpperCase();
    final minLength = prefix.length + 1 + suffix.length;

    final digits = <String>{};
    final letters = <String>{};

    for (final route in routes) {
      final number = route.number;
      if (number.length < minLength) continue;
      if (prefix.isNotEmpty && !number.startsWith(prefix)) continue;
      if (suffix.isNotEmpty && !number.startsWith(suffix, prefix.length + 1)) {
        continue;
      }
      final codeUnit = number.codeUnitAt(prefix.length);
      if (codeUnit >= 0x30 && codeUnit <= 0x39) {
        digits.add(number[prefix.length]);
      } else if (codeUnit >= 0x41 && codeUnit <= 0x5A) {
        letters.add(number[prefix.length]);
      }
    }

    return (
      digits: Set.unmodifiable(digits),
      letters: Set.unmodifiable(letters),
    );
  }
}

/// User-pinned directional bus route persisted in `HomeStore`.
///
/// Implements value equality over [number], [direction], and [serviceType],
/// matching [routeKey] and [key].
class PinnedRoute {
  const PinnedRoute({
    required this.number,
    required this.direction,
    required this.serviceType,
  });

  factory PinnedRoute.fromRoute(BusRoute route) {
    return PinnedRoute(
      number: route.number,
      direction: route.direction,
      serviceType: route.serviceType,
    );
  }

  final String number;
  final BusDirection direction;
  final int serviceType;

  RouteKey get routeKey =>
      (number: number, direction: direction, serviceType: serviceType);

  String get key => '$number:${direction.code}:$serviceType';

  factory PinnedRoute.fromJson(JsonObject object) {
    return PinnedRoute(
      number: _routeNumber(object),
      direction: BusDirection.fromJson(object['bound']),
      serviceType: _positiveInt(object, 'service_type'),
    );
  }

  JsonObject toJson() => {
    'route': number,
    'bound': direction.code,
    'service_type': serviceType,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PinnedRoute &&
            number == other.number &&
            direction == other.direction &&
            serviceType == other.serviceType;
  }

  @override
  int get hashCode => Object.hash(number, direction, serviceType);
}

const double _earthRadiusMeters = 6371000.0;
final RegExp _routeTokenPattern = RegExp(r'^([A-Z]*)(\d+)([A-Z]*)$');

/// Haversine great-circle distance in meters between two WGS84 coordinates.
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLon = (lon2 - lon1) * math.pi / 180.0;
  final rLat1 = lat1 * math.pi / 180.0;
  final rLat2 = lat2 * math.pi / 180.0;

  final sinHalfLat = math.sin(dLat / 2);
  final sinHalfLon = math.sin(dLon / 2);
  final a =
      sinHalfLat * sinHalfLat +
      math.cos(rLat1) * math.cos(rLat2) * sinHalfLon * sinHalfLon;
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return _earthRadiusMeters * c;
}

/// Formats a distance in meters as Traditional Chinese meters or kilometers.
String formatDistanceMeters(double meters) {
  if (meters < 1000) return '${meters.round()} 米';
  return '${(meters / 1000).toStringAsFixed(1)} 公里';
}

/// A [BusStop] paired with its distance from the user's current location.
class NearbyStop {
  const NearbyStop({required this.stop, required this.distanceMeters});

  final BusStop stop;
  final double distanceMeters;
}

/// Maximum distance in meters within which a route's closest stop is highlighted.
const double closestRouteStopMaxDistanceMeters = 800;

/// Returns the index and distance of the closest stop in [stops] to
/// ([latitude], [longitude]) within [maxDistanceMeters], or `null` if
/// coordinates are invalid, [maxDistanceMeters] is negative/NaN, no stop has
/// coordinates in [stopsById], or the closest stop exceeds [maxDistanceMeters]
/// (passing `null` disables the cutoff).
({int index, double distanceMeters})? findClosestRouteStop({
  required List<RouteStop> stops,
  required Map<String, BusStop> stopsById,
  required double latitude,
  required double longitude,
  double? maxDistanceMeters = closestRouteStopMaxDistanceMeters,
}) {
  if (!latitude.isFinite || !longitude.isFinite) return null;
  if (maxDistanceMeters != null &&
      (maxDistanceMeters.isNaN || maxDistanceMeters < 0)) {
    return null;
  }
  var bestIndex = -1;
  var bestDistance = double.infinity;
  for (var i = 0; i < stops.length; i++) {
    final stop = stopsById[stops[i].stopId];
    final stopLat = stop?.latitude;
    final stopLon = stop?.longitude;
    if (stopLat == null || stopLon == null) continue;
    final meters = distanceMeters(latitude, longitude, stopLat, stopLon);
    if (meters.isFinite && meters < bestDistance) {
      bestDistance = meters;
      bestIndex = i;
    }
  }
  if (bestIndex < 0) return null;
  if (maxDistanceMeters != null && bestDistance > maxDistanceMeters) {
    return null;
  }
  return (index: bestIndex, distanceMeters: bestDistance);
}

/// Natural sort comparison for Hong Kong bus route numbers.
///
/// Routes without a leading letter precede prefixed routes (e.g. `72` < `72A` <
/// `72X` < `271` < `A41` < `N271`).
int compareRouteNumbers(String a, String b) {
  final matchA = _routeTokenPattern.firstMatch(a);
  final matchB = _routeTokenPattern.firstMatch(b);
  if (matchA == null || matchB == null) {
    return a.compareTo(b);
  }
  final prefixA = matchA.group(1)!;
  final prefixB = matchB.group(1)!;
  if (prefixA.isEmpty != prefixB.isEmpty) {
    return prefixA.isEmpty ? -1 : 1;
  }
  final byPrefix = prefixA.compareTo(prefixB);
  if (byPrefix != 0) return byPrefix;

  final numA = int.parse(matchA.group(2)!);
  final numB = int.parse(matchB.group(2)!);
  final byNum = numA.compareTo(numB);
  if (byNum != 0) return byNum;

  return matchA.group(3)!.compareTo(matchB.group(3)!);
}

/// A directional [BusRoute] serving a specific [RouteStop] with its upcoming [arrivals].
class NearbyStopRoute {
  NearbyStopRoute({
    required this.route,
    required this.stop,
    required List<BusArrival> arrivals,
  }) : arrivals = List.unmodifiable(arrivals);

  final BusRoute route;
  final RouteStop stop;
  final List<BusArrival> arrivals;
}

/// Groups raw `/stop-eta` [arrivals] at [stopId] into sorted [NearbyStopRoute] entries.
List<NearbyStopRoute> groupStopArrivals({
  required String stopId,
  required List<BusArrival> arrivals,
  required Catalog catalog,
}) {
  final grouped =
      <
        ({
          String number,
          BusDirection direction,
          int serviceType,
          int sequence,
        }),
        List<BusArrival>
      >{};

  for (final arrival in arrivals) {
    final routeKey = (
      number: arrival.number,
      direction: arrival.direction,
      serviceType: arrival.serviceType,
    );
    if (!catalog.routesByKey.containsKey(routeKey)) continue;
    final groupKey = (
      number: arrival.number,
      direction: arrival.direction,
      serviceType: arrival.serviceType,
      sequence: arrival.sequence,
    );
    grouped.putIfAbsent(groupKey, () => <BusArrival>[]).add(arrival);
  }

  final result = <NearbyStopRoute>[];
  for (final entry in grouped.entries) {
    final key = entry.key;
    final route =
        catalog.routesByKey[(
          number: key.number,
          direction: key.direction,
          serviceType: key.serviceType,
        )];
    if (route == null) continue;
    final sortedArrivals = List<BusArrival>.of(entry.value)
      ..sort((a, b) => a.etaSequence.compareTo(b.etaSequence));
    result.add(
      NearbyStopRoute(
        route: route,
        stop: RouteStop(
          number: key.number,
          direction: key.direction,
          serviceType: key.serviceType,
          sequence: key.sequence,
          stopId: stopId,
        ),
        arrivals: sortedArrivals.take(3).toList(),
      ),
    );
  }

  result.sort((a, b) {
    final byNumber = compareRouteNumbers(a.route.number, b.route.number);
    if (byNumber != 0) return byNumber;
    final byDirection = a.route.direction.index.compareTo(
      b.route.direction.index,
    );
    if (byDirection != 0) return byDirection;
    final byService = a.route.serviceType.compareTo(b.route.serviceType);
    if (byService != 0) return byService;
    return a.stop.sequence.compareTo(b.stop.sequence);
  });

  return result;
}

/// Grouping mode for pinned stops on the Home (`我的`) tab.
enum HomeGroupBy {
  none('none', '預設排序'),
  stop('stop', '按巴士站分組'),
  route('route', '按路線分組');

  const HomeGroupBy(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static HomeGroupBy fromStorage(Object? value) {
    return switch (value) {
      'stop' => HomeGroupBy.stop,
      'route' => HomeGroupBy.route,
      _ => HomeGroupBy.none,
    };
  }
}

/// A group of pinned [RouteStop] entries sharing a stop or route number,
/// paired with each entry's original index in `HomeStore.pinnedStops`.
class PinnedStopGroup {
  const PinnedStopGroup({required this.key, required this.items});

  final String key;
  final List<({RouteStop stop, int originalIndex})> items;
}

/// Groups [stops] according to [groupBy], preserving each item's original index.
List<PinnedStopGroup> groupPinnedStops(
  List<RouteStop> stops,
  HomeGroupBy groupBy,
) {
  if (stops.isEmpty) return const [];

  if (groupBy == HomeGroupBy.none) {
    return [
      PinnedStopGroup(
        key: '',
        items: [
          for (var i = 0; i < stops.length; i++)
            (stop: stops[i], originalIndex: i),
        ],
      ),
    ];
  }

  final buckets = <String, List<({RouteStop stop, int originalIndex})>>{};
  for (var i = 0; i < stops.length; i++) {
    final stop = stops[i];
    final key = switch (groupBy) {
      HomeGroupBy.stop => stop.stopId,
      HomeGroupBy.route => stop.number,
      HomeGroupBy.none => '',
    };
    buckets
        .putIfAbsent(key, () => <({RouteStop stop, int originalIndex})>[])
        .add((stop: stop, originalIndex: i));
  }

  final groups = [
    for (final entry in buckets.entries)
      PinnedStopGroup(key: entry.key, items: List.unmodifiable(entry.value)),
  ];

  if (groupBy == HomeGroupBy.route) {
    groups.sort((a, b) => compareRouteNumbers(a.key, b.key));
  }

  return groups;
}

/// Immutable collection of bookmarked [RouteStop] and [PinnedRoute] entries.
class BookmarkCollection {
  BookmarkCollection({
    required this.id,
    required this.name,
    List<RouteStop> stops = const [],
    List<PinnedRoute> routes = const [],
    this.groupBy = HomeGroupBy.none,
  }) : stops = List.unmodifiable(stops),
       routes = List.unmodifiable(routes);

  static const String homeId = 'home';
  static const String searchHistoryId = 'search_history';
  static const String homeName = '我的';
  static const String searchHistoryName = '搜尋紀錄';

  final String id;
  final String name;
  final List<RouteStop> stops;
  final List<PinnedRoute> routes;
  final HomeGroupBy groupBy;

  bool get isEmpty => stops.isEmpty && routes.isEmpty;

  factory BookmarkCollection.fromJson(JsonObject object) {
    final id = jsonString(object, 'id');
    final name = jsonString(object, 'name');

    final seenStopKeys = <String>{};
    final stops = <RouteStop>[
      if (object['stops'] case final Object rawStops)
        for (final value in jsonList(rawStops))
          if (RouteStop.fromJson(jsonObject(value)) case final stop
              when seenStopKeys.add(stop.key))
            stop,
    ];

    final seenRouteKeys = <String>{};
    final routes = <PinnedRoute>[
      if (object['routes'] case final Object rawRoutes)
        for (final value in jsonList(rawRoutes))
          if (PinnedRoute.fromJson(jsonObject(value)) case final route
              when seenRouteKeys.add(route.key))
            route,
    ];

    return BookmarkCollection(
      id: id,
      name: name,
      stops: stops,
      routes: routes,
      groupBy: HomeGroupBy.fromStorage(object['group_by']),
    );
  }

  JsonObject toJson() => {
    'id': id,
    'name': name,
    'stops': stops.map((stop) => stop.toJson()).toList(),
    'routes': routes.map((route) => route.toJson()).toList(),
    'group_by': groupBy.storageValue,
  };
}
