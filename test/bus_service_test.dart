import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plan0/bus_service.dart';
import 'package:plan0/models.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Directory> tempCacheDir() async {
    final dir = await createTestCacheDir();
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    return dir;
  }

  test('route identity includes direction and service variant', () {
    final catalog = fixtureCatalog();
    expect(catalog.routesByKey.length, 5);
    final normal = BusRoute.fromJson(routeJson[3]);
    final special = BusRoute.fromJson(routeJson[4]);
    expect(normal.key, isNot(special.key));
    expect(catalog.routesByKey[initialPlan.last.routeKey]?.serviceType, 2);
    expect(
      BusRoute.fromJson({...routeJson.first, 'service_type': 1}).key,
      BusRoute.fromJson(routeJson.first).key,
    );
  });

  test('search is a trimmed case-insensitive prefix and keeps variants', () {
    final catalog = fixtureCatalog();
    expect(catalog.search(' 72a ').length, 2);
    expect(catalog.search('271').map((route) => route.serviceType), [1, 2]);
    expect(catalog.search('2A'), isEmpty);
    expect(catalog.search(''), hasLength(5));
  });

  test('rejects invalid directions, IDs and numeric API fields', () {
    for (final changes in <JsonObject>[
      {'bound': 'X'},
      {'service_type': 0},
      {'service_type': 'invalid'},
      {'route': '../72A'},
      {'dest_tc': null},
    ]) {
      expect(
        () => BusRoute.fromJson({...routeJson.first, ...changes}),
        throwsFormatException,
      );
    }
    expect(
      () => RouteStop.fromJson({...initialPlan.first.toJson(), 'seq': '-1'}),
      throwsFormatException,
    );
    expect(
      () => BusStop.fromJson({'stop': 'bad', 'name_tc': '赤泥坪'}),
      throwsFormatException,
    );
    expect(
      () => dataList({'data': <String, Object?>{}}, BusRoute.fromJson),
      throwsFormatException,
    );
  });

  test('decodes fractional offset timestamps, null ETAs and remarks', () {
    final arrival = BusArrival.fromJson(
      arrivalJson(eta: '2026-11-07T22:03:30.123+08:00'),
    );
    expect(arrival.eta, DateTime.utc(2026, 11, 7, 14, 3, 30, 123));
    expect(arrival.minutesUntil(testTime), 3);
    final unavailable = BusArrival.fromJson(
      arrivalJson(eta: null, remark: null),
    );
    expect(unavailable.minutesUntil(testTime), isNull);
    expect(unavailable.remark, '');
    final passed = BusArrival.fromJson(
      arrivalJson(eta: '2026-11-07T21:59:00+08:00'),
    );
    expect(passed.minutesUntil(testTime), 0);
    expect(
      () => BusArrival.fromJson(arrivalJson(eta: 'not-a-date')),
      throwsFormatException,
    );
    expect(formatHongKongTime(testTime), '2026-11-07 22:00');
  });

  test(
    'catalog persists compact UTF-8 data and is reusable without network',
    () async {
      final cacheDir = await tempCacheDir();
      final requests = <Uri>[];
      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => testTime,
        client: MockClient((request) async {
          requests.add(request.url);
          return fixtureResponse(request);
        }),
      );
      addTearDown(service.close);
      final first = await service.loadCatalog();
      expect(
        first.data.stopsById[initialPlan.first.stopId]?.name,
        '赤泥坪 (ST255)',
      );
      expect(first.warning, isNull);
      expect(
        requests.map((uri) => uri.path),
        unorderedEquals([
          '/v1/transport/kmb/route/',
          '/v1/transport/kmb/stop/',
        ]),
      );
      expect(requests.every((uri) => uri.scheme == 'https'), isTrue);
      await service.loadCatalog();
      expect(requests, hasLength(2));
      final reopened = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => testTime,
        client: MockClient(
          (request) async => throw http.ClientException('offline'),
        ),
      );
      addTearDown(reopened.close);
      final cached = await reopened.loadCatalog();
      expect(cached.warning, isNull);
      expect(
        cached.data.routesByKey[initialPlan.last.routeKey]?.serviceType,
        2,
      );
      final cacheFile = testCacheFile(cacheDir, 'catalog.json');
      expect(await cacheFile.exists(), isTrue);
      final stored = jsonObject(jsonDecode(await cacheFile.readAsString()));
      final data = jsonObject(stored['data']);
      expect(jsonObject(jsonList(data['stops']).first).keys, [
        'stop',
        'name_tc',
        'lat',
        'long',
      ]);
    },
  );

  test('loadCatalog fetches routes and stops concurrently', () async {
    final cacheDir = await tempCacheDir();
    final routeStarted = Completer<void>();
    final releaseRoute = Completer<void>();
    final stopRequestedBeforeRouteFinished = Completer<bool>();

    final service = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/route/')) {
          routeStarted.complete();
          await releaseRoute.future;
          return fixtureResponse(request);
        }
        if (request.url.path.endsWith('/stop/')) {
          await routeStarted.future;
          stopRequestedBeforeRouteFinished.complete(!releaseRoute.isCompleted);
          releaseRoute.complete();
          return fixtureResponse(request);
        }
        return fixtureResponse(request);
      }),
    );
    addTearDown(service.close);

    final result = await service.loadCatalog();
    expect(await stopRequestedBeforeRouteFinished.future, isTrue);
    expect(result.data.routes, hasLength(5));
  });

  test('loadCatalog fails fast on eagerError when one endpoint errors and sibling stalls', () async {
    final cacheDir = await tempCacheDir();
    final stalledRoute = Completer<http.Response>();
    var failStops = true;
    var time = testTime;

    final coldService = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => time,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/route/')) {
          return stalledRoute.future;
        }
        if (failStops && request.url.path.endsWith('/stop/')) {
          return apiResponse([], status: 503);
        }
        return fixtureResponse(request);
      }),
    );
    addTearDown(coldService.close);

    await expectLater(
      coldService.loadCatalog().timeout(const Duration(seconds: 2)),
      throwsA(
        isA<BusDataException>().having(
          (error) => error.message,
          'message',
          contains('HTTP 503'),
        ),
      ),
    );

    failStops = false;
    final warmService = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => time,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(warmService.close);
    await warmService.loadCatalog();

    failStops = true;
    time = testTime.add(const Duration(days: 1));
    final fallback = await coldService.loadCatalog().timeout(
      const Duration(seconds: 2),
    );
    expect(fallback.warning, contains('HTTP 503'));
    expect(fallback.data.routes, hasLength(5));
  });

  test(
    'daily cache expires at Hong Kong midnight rather than UTC midnight',
    () async {
      var time = DateTime.utc(2026, 11, 7, 15, 59);
      var requests = 0;
      final service = BusService(
        cacheDirectory: tempCacheDir,
        now: () => time,
        client: MockClient((request) async {
          requests++;
          return fixtureResponse(request);
        }),
      );
      addTearDown(service.close);
      await service.loadCatalog();
      time = DateTime.utc(2026, 11, 7, 16);
      await service.loadCatalog();
      expect(requests, 4);
    },
  );

  test('forced refresh bypasses a current-day cache', () async {
    var requests = 0;
    final service = BusService(
      cacheDirectory: tempCacheDir,
      now: () => testTime,
      client: MockClient((request) async {
        requests++;
        return fixtureResponse(request);
      }),
    );
    addTearDown(service.close);
    await service.loadCatalog();
    await service.loadCatalog(forceRefresh: true);
    expect(requests, 4);
  });

  test('forced refresh skips reading or decoding corrupt cache when network succeeds', () async {
    final cacheDir = await tempCacheDir();
    final cacheFile = testCacheFile(cacheDir, 'catalog.json');
    await cacheFile.parent.create(recursive: true);
    await cacheFile.writeAsString('{"fetched_at":"bad","data":{}}');

    final logs = <String?>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      logs.add(message);
    };
    addTearDown(() => debugPrint = previousDebugPrint);

    final service = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    final result = await service.loadCatalog(forceRefresh: true);
    expect(result.data.routes, hasLength(5));
    expect(result.warning, isNull);
    expect(
      logs.where((line) => line?.contains('已捨棄無效的巴士快取') ?? false),
      isEmpty,
    );
    expect(await cacheFile.readAsString(), contains('routes'));
  });

  test(
    'forced refresh falls back lazily to valid stale cache on network error',
    () async {
      final cacheDir = await tempCacheDir();
      var failStops = false;
      var time = testTime;
      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => time,
        client: MockClient((request) async {
          if (failStops && request.url.path.endsWith('/stop/')) {
            return apiResponse(<Object?>[], status: 503);
          }
          return fixtureResponse(request);
        }),
      );
      addTearDown(service.close);

      final first = await service.loadCatalog();
      failStops = true;
      time = testTime.add(const Duration(minutes: 5));
      final fallback = await service.loadCatalog(forceRefresh: true);
      expect(fallback.fetchedAt, first.fetchedAt);
      expect(fallback.warning, contains('HTTP 503'));
      expect(fallback.data.routes, hasLength(5));
    },
  );

  test(
    'forced refresh deletes corrupt cache lazily and rethrows network error',
    () async {
      final cacheDir = await tempCacheDir();
      final cacheFile = testCacheFile(cacheDir, 'catalog.json');
      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes([0xC3, 0x28]);

      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => testTime,
        client: MockClient(
          (request) async => throw http.ClientException('offline'),
        ),
      );
      addTearDown(service.close);

      await expectLater(
        service.loadCatalog(forceRefresh: true),
        throwsA(
          isA<BusDataException>().having(
            (error) => error.message,
            'message',
            contains('網絡連線'),
          ),
        ),
      );
      expect(await cacheFile.exists(), isFalse);
    },
  );

  test(
    'partial catalog failures keep the previous snapshot with a warning',
    () async {
      var failStops = false;
      var time = testTime;
      final cacheDir = await tempCacheDir();
      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => time,
        client: MockClient((request) async {
          if (failStops && request.url.path.endsWith('/stop/')) {
            return apiResponse([], status: 503);
          }
          return fixtureResponse(request);
        }),
      );
      addTearDown(service.close);
      final first = await service.loadCatalog();
      final cacheFile = testCacheFile(cacheDir, 'catalog.json');
      final original = await cacheFile.readAsString();
      failStops = true;
      time = testTime.add(const Duration(days: 1));
      final result = await service.loadCatalog();
      expect(result.fetchedAt, first.fetchedAt);
      expect(result.warning, contains('2026-11-07 22:00'));
      expect(result.warning, contains('HTTP 503'));
      expect(await cacheFile.readAsString(), original);
    },
  );

  for (final badPayload in <({String label, http.Response response})>[
    (label: 'invalid UTF-8', response: http.Response.bytes([0xC3, 0x28], 200)),
    (label: 'malformed JSON', response: http.Response('not JSON', 200)),
  ]) {
    test(
      'Isolate.run network ${badPayload.label} converts to BusDataException and falls back to stale cache',
      () async {
        final cacheDir = await tempCacheDir();
        var returnInvalidStops = true;
        var time = testTime;
        final service = BusService(
          cacheDirectory: () async => cacheDir,
          now: () => time,
          client: MockClient((request) async {
            if (returnInvalidStops && request.url.path.endsWith('/stop/')) {
              return badPayload.response;
            }
            return fixtureResponse(request);
          }),
        );
        addTearDown(service.close);

        await expectLater(
          service.loadCatalog(),
          throwsA(
            isA<BusDataException>().having(
              (error) => error.message,
              'message',
              contains('收到無效的巴士資料'),
            ),
          ),
        );

        returnInvalidStops = false;
        final valid = await service.loadCatalog();
        expect(valid.data.routes, hasLength(5));

        returnInvalidStops = true;
        time = testTime.add(const Duration(days: 1));
        final fallback = await service.loadCatalog();
        expect(fallback.fetchedAt, valid.fetchedAt);
        expect(fallback.warning, contains('收到無效的巴士資料'));
        expect(fallback.data.routes, hasLength(5));
      },
    );
  }

  test(
    'corrupt cache is discarded and replaced only by validated data',
    () async {
      final cacheDir = await tempCacheDir();
      final cacheFile = testCacheFile(cacheDir, 'catalog.json');
      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsString('{"fetched_at":"bad","data":{}}');

      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => testTime,
        client: MockClient((request) async => fixtureResponse(request)),
      );
      addTearDown(service.close);
      final result = await service.loadCatalog();
      expect(result.data.routes, hasLength(5));
      expect(result.warning, isNull);
      expect(await cacheFile.readAsString(), contains('routes'));
    },
  );

  test('corrupt cache file including invalid UTF-8 is deleted from disk even when network fails', () async {
    final cacheDir = await tempCacheDir();
    final cacheFile = testCacheFile(cacheDir, 'catalog.json');
    await cacheFile.parent.create(recursive: true);
    await cacheFile.writeAsBytes([0xC3, 0x28]);

    final service = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient(
        (request) async => throw http.ClientException('offline'),
      ),
    );
    addTearDown(service.close);

    await expectLater(service.loadCatalog(), throwsA(isA<BusDataException>()));
    expect(await cacheFile.exists(), isFalse);
  });

  test('unwritable cache path returns non-fatal save warning', () async {
    final cacheDir = await tempCacheDir();
    final blockerFile = File(
      '${cacheDir.path}${Platform.pathSeparator}plan0_v1',
    );
    await blockerFile.writeAsString('not a directory');

    final service = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    final result = await service.loadCatalog();
    expect(result.data.routes, hasLength(5));
    expect(result.warning, contains('無法儲存本機快取'));
  });

  test(
    'post-write rename failure returns save warning and cleans up temp file',
    () async {
      final cacheDir = await tempCacheDir();
      final cacheFile = testCacheFile(cacheDir, 'catalog.json');
      await Directory(cacheFile.path).create(recursive: true);

      final service = BusService(
        cacheDirectory: () async => cacheDir,
        now: () => testTime,
        client: MockClient((request) async => fixtureResponse(request)),
      );
      addTearDown(service.close);

      final result = await service.loadCatalog();
      expect(result.data.routes, hasLength(5));
      expect(result.warning, contains('無法儲存本機快取'));
      final leftoverTempFiles = cacheFile.parent
          .listSync()
          .where((entity) => entity.path.endsWith('.tmp'))
          .toList();
      expect(leftoverTempFiles, isEmpty);
    },
  );

  test('cache directory resolution error throws BusDataException', () async {
    final service = BusService(
      cacheDirectory: () async =>
          throw PlatformException(code: 'unavailable', message: 'no cache dir'),
      now: () => testTime,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    await expectLater(
      service.loadCatalog(),
      throwsA(
        isA<BusDataException>().having(
          (error) => error.message,
          'message',
          contains('無法開啟本機快取'),
        ),
      ),
    );
  });

  test('MissingPlatformDirectoryException converts to BusDataException and recovers on retry', () async {
    final cacheDir = await tempCacheDir();
    var fail = true;
    final service = BusService(
      cacheDirectory: () async {
        if (fail) {
          throw MissingPlatformDirectoryException('unable to get cache dir');
        }
        return cacheDir;
      },
      now: () => testTime,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    await expectLater(
      service.loadCatalog(),
      throwsA(
        isA<BusDataException>()
            .having((error) => error.message, 'message', contains('無法開啟本機快取'))
            .having(
              (error) => error.message,
              'message',
              contains('unable to get cache dir'),
            ),
      ),
    );

    fail = false;
    final recovered = await service.loadCatalog();
    expect(recovered.data.routes, hasLength(5));
    expect(recovered.warning, isNull);
  });

  test('concurrent loads coalesce cache directory resolution', () async {
    final cacheDir = await tempCacheDir();
    final gate = Completer<Directory>();
    var calls = 0;

    final service = BusService(
      cacheDirectory: () {
        calls++;
        return gate.future;
      },
      now: () => testTime,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    final route = BusRoute.fromJson(routeJson.first);
    final futures = Future.wait<Object>([
      service.loadCatalog(),
      service.loadRouteStops(route),
    ]);
    gate.complete(cacheDir);
    await futures;

    expect(calls, 1);
    expect(await testCacheFile(cacheDir, 'catalog.json').exists(), isTrue);
    expect(
      await testCacheFile(cacheDir, 'stops_72A_O_1.json').exists(),
      isTrue,
    );
  });

  test('metadata cache never hides an initial network failure', () async {
    final service = BusService(
      cacheDirectory: tempCacheDir,
      client: MockClient(
        (request) async => throw http.ClientException('offline'),
      ),
    );
    addTearDown(service.close);
    await expectLater(
      service.loadCatalog(),
      throwsA(
        isA<BusDataException>().having(
          (error) => error.message,
          'message',
          contains('網絡連線'),
        ),
      ),
    );
  });

  test(
    'route stop caches are independent of the catalog and other variants',
    () async {
      final requests = <String>[];
      final service = BusService(
        cacheDirectory: tempCacheDir,
        now: () => testTime,
        client: MockClient((request) async {
          requests.add(request.url.path);
          return fixtureResponse(request);
        }),
      );
      addTearDown(service.close);
      await service.loadCatalog();
      final normal = BusRoute.fromJson(routeJson[3]);
      final special = BusRoute.fromJson(routeJson[4]);
      expect((await service.loadRouteStops(normal)).data, isEmpty);
      final result = await service.loadRouteStops(special);
      expect(result.data.single.serviceType, 2);
      await service.loadRouteStops(special);
      expect(
        requests.take(2),
        unorderedEquals([
          '/v1/transport/kmb/route/',
          '/v1/transport/kmb/stop/',
        ]),
      );
      expect(requests.skip(2), [
        '/v1/transport/kmb/route-stop/271/inbound/1',
        '/v1/transport/kmb/route-stop/271/inbound/2',
      ]);
    },
  );

  test('loadRouteStops validates route filename inputs with ArgumentError', () {
    final service = BusService(
      cacheDirectory: tempCacheDir,
      client: MockClient((request) async => fixtureResponse(request)),
    );
    addTearDown(service.close);

    expect(
      () => service.loadRouteStops(
        const BusRoute(
          number: '../72A',
          direction: BusDirection.outbound,
          serviceType: 1,
          origin: 'A',
          destination: 'B',
        ),
      ),
      throwsArgumentError,
    );
    expect(
      () => service.loadRouteStops(
        const BusRoute(
          number: '72A',
          direction: BusDirection.outbound,
          serviceType: 0,
          origin: 'A',
          destination: 'B',
        ),
      ),
      throwsArgumentError,
    );
  });

  test(
    'route stops are sorted numerically and mismatched legs are rejected',
    () async {
      var wrongDirection = false;
      final service = BusService(
        cacheDirectory: tempCacheDir,
        now: () => testTime,
        client: MockClient(
          (request) async => apiResponse([
            {...initialPlan.first.toJson(), 'seq': '100'},
            initialPlan[1].toJson(),
            {
              ...initialPlan.first.toJson(),
              'seq': '16',
              if (wrongDirection) 'bound': 'I',
            },
          ]),
        ),
      );
      addTearDown(service.close);
      final route = BusRoute.fromJson(routeJson.first);
      final result = await service.loadRouteStops(route);
      expect(result.data.map((stop) => stop.sequence), [16, 27, 100]);
      wrongDirection = true;
      final fallback = await service.loadRouteStops(route, forceRefresh: true);
      expect(fallback.warning, contains('站點清單與路線方向或班次不符'));
      expect(fallback.data.map((stop) => stop.sequence), [16, 27, 100]);
    },
  );

  test('ETA filters route, direction, service and sequence before sorting top three', () async {
    var requests = 0;
    final service = BusService(
      client: MockClient((request) async {
        requests++;
        expect(
          request.url.path,
          '/v1/transport/kmb/eta/DF3F6652DC307265/72A/1',
        );
        return apiResponse([
          arrivalJson(etaSequence: 3),
          {...arrivalJson(), 'dir': 'I'},
          {...arrivalJson(), 'service_type': 2},
          {...arrivalJson(), 'seq': 27},
          {...arrivalJson(), 'route': '271'},
          arrivalJson(etaSequence: 1, eta: null, remark: '最後班次已過'),
          arrivalJson(etaSequence: 4),
          arrivalJson(etaSequence: 2),
        ]);
      }),
    );
    addTearDown(service.close);
    final result = await service.fetchEtas(initialPlan.first);
    expect(result.map((arrival) => arrival.etaSequence), [1, 2, 3]);
    expect(result.first.eta, isNull);
    expect(result.first.remark, '最後班次已過');
    await service.fetchEtas(initialPlan.first);
    expect(requests, 2);
  });

  test('live requests bypass the API five-minute HTTP cache', () async {
    var time = testTime;
    final urls = <Uri>[];
    final service = BusService(
      now: () => time,
      client: MockClient((request) async {
        urls.add(request.url);
        return fixtureResponse(request);
      }),
    );
    addTearDown(service.close);
    await service.fetchEtas(initialPlan.first);
    time = testTime.add(const Duration(seconds: 30));
    await service.fetchEtas(initialPlan.first);
    expect(
      urls.first.queryParameters['t'],
      testTime.microsecondsSinceEpoch.toString(),
    );
    expect(
      urls.last.queryParameters['t'],
      time.microsecondsSinceEpoch.toString(),
    );
    expect(urls.first, isNot(urls.last));
  });

  for (final response in [
    apiResponse([], status: 500),
    http.Response('not JSON', 200),
    apiResponse({}),
    http.Response.bytes([0xC3, 0x28], 200),
    apiResponse([arrivalJson(eta: 'invalid')]),
  ]) {
    test(
      'invalid HTTP or JSON response is reported (${response.statusCode}, ${response.bodyBytes.length} bytes)',
      () async {
        final service = BusService(
          client: MockClient((request) async => response),
        );
        addTearDown(service.close);
        await expectLater(
          service.fetchEtas(initialPlan.first),
          throwsA(isA<BusDataException>()),
        );
      },
    );
  }

  test('timeouts become an actionable error', () async {
    final service = BusService(
      client: MockClient((request) async => throw TimeoutException('timeout')),
    );
    addTearDown(service.close);
    await expectLater(
      service.fetchEtas(initialPlan.first),
      throwsA(
        isA<BusDataException>().having(
          (error) => error.message,
          'message',
          contains('逾時'),
        ),
      ),
    );
  });

  test('loadCatalog refreshes same-day cache when stops lack coordinates and falls back when offline', () async {
    final cacheDir = await tempCacheDir();
    final cacheFile = testCacheFile(cacheDir, 'catalog.json');
    await cacheFile.parent.create(recursive: true);
    final legacyCatalog = Catalog(
      routes: routeJson.map(BusRoute.fromJson).toList(),
      stops: const [BusStop(id: 'DF3F6652DC307265', name: '赤泥坪 (ST255)')],
    );
    await cacheFile.writeAsString(
      jsonEncode({
        'fetched_at': testTime.toUtc().toIso8601String(),
        'data': legacyCatalog.toJson(),
      }),
    );

    final offlineService = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient(
        (request) async => throw http.ClientException('offline'),
      ),
    );
    addTearDown(offlineService.close);
    final offlineFallback = await offlineService.loadCatalog();
    expect(offlineFallback.warning, isNotNull);
    expect(
      offlineFallback.data.stopsById['DF3F6652DC307265']?.hasLocation,
      isFalse,
    );

    var requests = 0;
    final onlineService = BusService(
      cacheDirectory: () async => cacheDir,
      now: () => testTime,
      client: MockClient((request) async {
        requests++;
        return fixtureResponse(request);
      }),
    );
    addTearDown(onlineService.close);
    final upgraded = await onlineService.loadCatalog();
    expect(requests, 2);
    expect(upgraded.warning, isNull);
    expect(upgraded.data.stopsById['DF3F6652DC307265']?.hasLocation, isTrue);
  });

  test('fetchStopEtas queries stop-eta endpoint with cache-buster and validates stopId', () async {
    final urls = <Uri>[];
    final service = BusService(
      now: () => testTime,
      client: MockClient((request) async {
        urls.add(request.url);
        return fixtureResponse(request);
      }),
    );
    addTearDown(service.close);

    expect(() => service.fetchStopEtas('../bad'), throwsArgumentError);

    final arrivals = await service.fetchStopEtas('DF3F6652DC307265');
    expect(arrivals, hasLength(1));
    expect(arrivals.first.number, '72A');
    expect(urls.single.path, '/v1/transport/kmb/stop-eta/DF3F6652DC307265');
    expect(
      urls.single.queryParameters['t'],
      testTime.microsecondsSinceEpoch.toString(),
    );
  });
}
