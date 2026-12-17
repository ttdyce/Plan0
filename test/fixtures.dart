import 'dart:convert';
import 'dart:io';

import 'package:plan0/models.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

final testTime = DateTime.parse('2026-11-07T22:00:00+08:00');

const initialPlan = [
  RouteStop(
    number: '72A',
    direction: BusDirection.outbound,
    serviceType: 1,
    sequence: 16,
    stopId: 'DF3F6652DC307265',
  ),
  RouteStop(
    number: '72A',
    direction: BusDirection.outbound,
    serviceType: 1,
    sequence: 27,
    stopId: '05485C36CA334A81',
  ),
  RouteStop(
    number: '72X',
    direction: BusDirection.inbound,
    serviceType: 1,
    sequence: 16,
    stopId: '4EF065C6D7FCCFE7',
  ),
  RouteStop(
    number: '271',
    direction: BusDirection.inbound,
    serviceType: 2,
    sequence: 21,
    stopId: 'C55F50E43F6108EB',
  ),
];

const routeJson = <JsonObject>[
  {
    'route': '72A',
    'bound': 'O',
    'service_type': '1',
    'orig_tc': '大圍站',
    'dest_tc': '大埔工業邨',
  },
  {
    'route': '72A',
    'bound': 'I',
    'service_type': '1',
    'orig_tc': '大埔工業邨',
    'dest_tc': '大圍站',
  },
  {
    'route': '72X',
    'bound': 'I',
    'service_type': '1',
    'orig_tc': '旺角(柏景灣)',
    'dest_tc': '富蝶總站',
  },
  {
    'route': '271',
    'bound': 'I',
    'service_type': '1',
    'orig_tc': '高鐵(西九龍站)',
    'dest_tc': '大埔(富亨)',
  },
  {
    'route': '271',
    'bound': 'I',
    'service_type': '2',
    'orig_tc': '高鐵(西九龍站)',
    'dest_tc': '大埔(富亨)',
  },
];

const stopJson = <JsonObject>[
  {
    'stop': 'DF3F6652DC307265',
    'name_tc': '赤泥坪 (ST255)',
    'lat': '22.423364',
    'long': '114.202784',
  },
  {
    'stop': '05485C36CA334A81',
    'name_tc': '廣福道轉車站 (TP276)',
    'lat': '22.448120',
    'long': '114.165310',
  },
  {
    'stop': '4EF065C6D7FCCFE7',
    'name_tc': '廣福道轉車站 (TP278)',
    'lat': '22.448350',
    'long': '114.165520',
  },
  {
    'stop': 'C55F50E43F6108EB',
    'name_tc': '廣福道轉車站 (TP279)',
    'lat': '22.448600',
    'long': '114.165750',
  },
];

Catalog fixtureCatalog() => Catalog(
  routes: routeJson.map(BusRoute.fromJson).toList(),
  stops: stopJson.map(BusStop.fromJson),
);

JsonObject arrivalJson({
  RouteStop? stop,
  int etaSequence = 1,
  String? eta = '2026-11-07T22:03:00+08:00',
  String? remark = '',
  String company = 'KMB',
}) {
  final item = stop ?? initialPlan.first;
  return {
    'co': company,
    'route': item.number,
    'dir': item.direction.code,
    'service_type': item.serviceType,
    'seq': item.sequence,
    'eta_seq': etaSequence,
    'eta': eta,
    'rmk_tc': remark,
  };
}

http.Response apiResponse(Object? data, {int status = 200}) {
  return http.Response.bytes(utf8.encode(jsonEncode({'data': data})), status);
}

http.Response fixtureResponse(http.Request request) {
  final parts = request.url.pathSegments;
  return switch (parts[3]) {
    'route' => apiResponse(routeJson),
    'stop' => apiResponse(stopJson),
    'route-stop' => apiResponse(
      initialPlan
          .where(
            (stop) =>
                stop.number == parts[4] &&
                stop.direction.apiName == parts[5] &&
                stop.serviceType.toString() == parts[6],
          )
          .map((stop) => stop.toJson())
          .toList(),
    ),
    'eta' => apiResponse([
      arrivalJson(
        stop: initialPlan.firstWhere(
          (stop) =>
              stop.stopId == parts[4] &&
              stop.number == parts[5] &&
              stop.serviceType.toString() == parts[6],
        ),
      ),
    ]),
    'stop-eta' => apiResponse([
      for (final stop in initialPlan.where((stop) => stop.stopId == parts[4]))
        arrivalJson(stop: stop),
    ]),
    _ => throw StateError('Unexpected request: ${request.url}'),
  };
}

Future<Directory> createTestCacheDir() {
  return Directory.systemTemp.createTemp('plan0_test_');
}

File testCacheFile(Directory cacheDir, String fileName) {
  return File(
    '${cacheDir.path}${Platform.pathSeparator}plan0_v1${Platform.pathSeparator}$fileName',
  );
}

Future<SharedPreferences> testPreferences([
  Map<String, Object> values = const {},
]) {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}
