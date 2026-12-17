import 'package:flutter_test/flutter_test.dart';
import 'package:plan0/models.dart';

Catalog _sampleCatalog() {
  BusRoute route(String number) => BusRoute(
    number: number,
    direction: BusDirection.outbound,
    serviceType: 1,
    origin: '起點',
    destination: '終點',
  );

  return Catalog(
    routes: [
      route('70K'),
      route('72'),
      route('72A'),
      route('72X'),
      route('720'),
      route('74X'),
      route('271'),
      route('272X'),
      route('A41'),
      route('N271'),
      route('NA47'),
    ],
    stops: const [],
  );
}

void main() {
  group('BusStop.splitStopName', () {
    test('extracts standard trailing pole code', () {
      expect(BusStop.splitStopName('赤泥坪 (ST255)'), (
        name: '赤泥坪',
        code: 'ST255',
      ));
      expect(BusStop.splitStopName('廣福道轉車站 (TP279)'), (
        name: '廣福道轉車站',
        code: 'TP279',
      ));
    });

    test('preserves earlier parenthesized bay/platform info', () {
      expect(BusStop.splitStopName('大圍站總站 (G8) (TA947)'), (
        name: '大圍站總站 (G8)',
        code: 'TA947',
      ));
    });

    test('returns null code when stop name has no trailing pole code', () {
      expect(BusStop.splitStopName('沙田市中心總站'), (name: '沙田市中心總站', code: null));
      expect(BusStop.splitStopName('大圍站總站 (G8)'), (
        name: '大圍站總站 (G8)',
        code: null,
      ));
    });

    test('does not strip non-code Chinese or English descriptors', () {
      expect(BusStop.splitStopName('香港中文大學 (循環線)'), (
        name: '香港中文大學 (循環線)',
        code: null,
      ));
      expect(BusStop.splitStopName('沙田站 (North)'), (
        name: '沙田站 (North)',
        code: null,
      ));
      expect(BusStop.splitStopName('尖沙咀碼頭 (Exit L6)'), (
        name: '尖沙咀碼頭 (Exit L6)',
        code: null,
      ));
    });

    test('keeps raw name if stripping would leave an empty name', () {
      expect(BusStop.splitStopName(' (ST255)'), (name: ' (ST255)', code: null));
    });
  });

  group('BusStop getters', () {
    test(
      'displayName and stopCode reflect splitStopName without altering JSON',
      () {
        final stop = BusStop.fromJson({
          'stop': 'DF3F6652DC307265',
          'name_tc': '赤泥坪 (ST255)',
        });
        expect(stop.id, 'DF3F6652DC307265');
        expect(stop.name, '赤泥坪 (ST255)');
        expect(stop.displayName, '赤泥坪');
        expect(stop.stopCode, 'ST255');
        expect(stop.toJson(), {
          'stop': 'DF3F6652DC307265',
          'name_tc': '赤泥坪 (ST255)',
        });
      },
    );

    test('displayName and stopCode handle names without trailing codes', () {
      const stop = BusStop(id: 'DF3F6652DC307265', name: '沙田市中心總站');
      expect(stop.displayName, '沙田市中心總站');
      expect(stop.stopCode, isNull);
      expect(stop.hasLocation, isFalse);
    });

    test('parses string and numeric coordinates and rejects invalid ones', () {
      final fromStrings = BusStop.fromJson({
        'stop': 'DF3F6652DC307265',
        'name_tc': '赤泥坪 (ST255)',
        'lat': '22.423364',
        'long': '114.202784',
      });
      expect(fromStrings.hasLocation, isTrue);
      expect(fromStrings.latitude, closeTo(22.423364, 1e-6));
      expect(fromStrings.longitude, closeTo(114.202784, 1e-6));
      expect(fromStrings.toJson(), {
        'stop': 'DF3F6652DC307265',
        'name_tc': '赤泥坪 (ST255)',
        'lat': 22.423364,
        'long': 114.202784,
      });

      final fromNums = BusStop.fromJson({
        'stop': 'DF3F6652DC307265',
        'name_tc': '赤泥坪',
        'lat': 22.4,
        'long': 114.2,
      });
      expect(fromNums.latitude, 22.4);
      expect(fromNums.longitude, 114.2);

      expect(
        () => BusStop.fromJson({
          'stop': 'DF3F6652DC307265',
          'name_tc': '赤泥坪',
          'lat': '22.4',
        }),
        throwsFormatException,
      );
      expect(
        () => BusStop.fromJson({
          'stop': 'DF3F6652DC307265',
          'name_tc': '赤泥坪',
          'lat': '91.0',
          'long': '114.2',
        }),
        throwsFormatException,
      );
      expect(
        () => BusStop.fromJson({
          'stop': 'DF3F6652DC307265',
          'name_tc': '赤泥坪',
          'lat': '22.4',
          'long': 'not-a-num',
        }),
        throwsFormatException,
      );
    });
  });

  group('nearby stop helpers', () {
    test('distanceMeters and formatDistanceMeters compute expected values', () {
      expect(distanceMeters(22.3, 114.1, 22.3, 114.1), 0);
      final meters = distanceMeters(22.44812, 114.16531, 22.44835, 114.16552);
      expect(meters, inInclusiveRange(25, 45));
      expect(formatDistanceMeters(84.6), '85 米');
      expect(formatDistanceMeters(1250), '1.3 公里');
    });

    test(
      'Catalog.nearbyStops filters by radius, skips missing coords, and limits',
      () {
        final catalog = Catalog(
          routes: const [],
          stops: const [
            BusStop(id: '0000000000000001', name: '無座標站'),
            BusStop(
              id: '0000000000000002',
              name: '較遠站',
              latitude: 22.4495,
              longitude: 114.1665,
            ),
            BusStop(
              id: '0000000000000003',
              name: '最近站',
              latitude: 22.44815,
              longitude: 114.16535,
            ),
            BusStop(
              id: '0000000000000004',
              name: '超距站',
              latitude: 22.4600,
              longitude: 114.1800,
            ),
          ],
        );

        final nearby = catalog.nearbyStops(
          latitude: 22.44812,
          longitude: 114.16531,
          radiusMeters: 400,
          limit: 2,
        );
        expect(nearby.map((entry) => entry.stop.id), [
          '0000000000000003',
          '0000000000000002',
        ]);

        final limited = catalog.nearbyStops(
          latitude: 22.44812,
          longitude: 114.16531,
          radiusMeters: 400,
          limit: 1,
        );
        expect(limited.map((entry) => entry.stop.id), ['0000000000000003']);
      },
    );

    test('compareRouteNumbers orders standard and letter-prefixed routes naturally', () {
      final numbers = ['N271', '72X', '271', 'A41', '72', '72A'];
      numbers.sort(compareRouteNumbers);
      expect(numbers, ['72', '72A', '72X', '271', 'A41', 'N271']);
    });

    test('groupStopArrivals groups, sorts, and skips unknown routes', () {
      final route72A = const BusRoute(
        number: '72A',
        direction: BusDirection.outbound,
        serviceType: 1,
        origin: '大圍站',
        destination: '大埔工業邨',
      );
      final route271 = const BusRoute(
        number: '271',
        direction: BusDirection.inbound,
        serviceType: 1,
        origin: '高鐵(西九龍站)',
        destination: '大埔(富亨)',
      );
      final catalog = Catalog(routes: [route271, route72A], stops: const []);
      final arrivals = [
        BusArrival.fromJson({
          'co': 'KMB',
          'route': '271',
          'dir': 'I',
          'service_type': 1,
          'seq': 21,
          'eta_seq': 2,
          'eta': '2026-11-07T22:10:00+08:00',
          'rmk_tc': '',
        }),
        BusArrival.fromJson({
          'co': 'KMB',
          'route': '72A',
          'dir': 'O',
          'service_type': 1,
          'seq': 16,
          'eta_seq': 1,
          'eta': '2026-11-07T22:03:00+08:00',
          'rmk_tc': '',
        }),
        BusArrival.fromJson({
          'co': 'KMB',
          'route': '999',
          'dir': 'O',
          'service_type': 1,
          'seq': 1,
          'eta_seq': 1,
          'eta': '2026-11-07T22:05:00+08:00',
          'rmk_tc': '',
        }),
      ];

      final grouped = groupStopArrivals(
        stopId: 'DF3F6652DC307265',
        arrivals: arrivals,
        catalog: catalog,
      );
      expect(grouped.map((g) => g.route.number), ['72A', '271']);
      expect(grouped.first.stop.stopId, 'DF3F6652DC307265');
      expect(grouped.first.stop.sequence, 16);
      expect(grouped.last.arrivals.single.etaSequence, 2);
    });
  });

  group('Catalog.validNextCharacters', () {
    test('computes matchable digits and letters across typing progression', () {
      final catalog = _sampleCatalog();

      final empty = catalog.validNextCharacters('');
      expect(empty.digits, {'2', '7'});
      expect(empty.letters, {'A', 'N'});

      final after7 = catalog.validNextCharacters('7');
      expect(after7.digits, {'0', '2', '4'});
      expect(after7.letters, isEmpty);

      final after72 = catalog.validNextCharacters('72');
      expect(after72.digits, {'0'});
      expect(after72.letters, {'A', 'X'});

      final after72X = catalog.validNextCharacters('72X');
      expect(after72X.digits, isEmpty);
      expect(after72X.letters, isEmpty);

      final afterN = catalog.validNextCharacters('N');
      expect(afterN.digits, {'2'});
      expect(afterN.letters, {'A'});
    });

    test('handles mid-string cursor/selection, whitespace, lowercase, and empty catalog', () {
      final catalog = _sampleCatalog();

      final midInsert = catalog.validNextCharacters(
        '7X',
        selectionStart: 1,
        selectionEnd: 1,
      );
      expect(midInsert.digits, {'2', '4'});
      expect(midInsert.letters, isEmpty);

      final replaceSelection = catalog.validNextCharacters(
        '79X',
        selectionStart: 1,
        selectionEnd: 2,
      );
      expect(replaceSelection.digits, {'2', '4'});
      expect(replaceSelection.letters, isEmpty);

      final lowercase = catalog.validNextCharacters('n');
      expect(lowercase.digits, {'2'});
      expect(lowercase.letters, {'A'});

      final leadingSpace = catalog.validNextCharacters(' 7');
      expect(leadingSpace.digits, {'0', '2', '4'});
      expect(leadingSpace.letters, isEmpty);

      final missing = catalog.validNextCharacters('999');
      expect(missing.digits, isEmpty);
      expect(missing.letters, isEmpty);

      final emptyCatalog = Catalog(routes: const [], stops: const []);
      final fromEmpty = emptyCatalog.validNextCharacters('');
      expect(fromEmpty.digits, isEmpty);
      expect(fromEmpty.letters, isEmpty);
    });
  });

  group('route search text helpers', () {
    test(
      'insertRouteSearchText appends, inserts, replaces, and clamps selections',
      () {
        expect(insertRouteSearchText('72', 'A'), (text: '72A', offset: 3));
        expect(
          insertRouteSearchText('7X', '2', selectionStart: 1, selectionEnd: 1),
          (text: '72X', offset: 2),
        );
        expect(
          insertRouteSearchText('79X', '2', selectionStart: 1, selectionEnd: 2),
          (text: '72X', offset: 2),
        );
        expect(
          insertRouteSearchText('79X', '2', selectionStart: 2, selectionEnd: 1),
          (text: '72X', offset: 2),
        );
        expect(
          insertRouteSearchText(
            '72',
            'A',
            selectionStart: -1,
            selectionEnd: -1,
          ),
          (text: '72A', offset: 3),
        );
        expect(
          insertRouteSearchText(
            '72',
            'A',
            selectionStart: 99,
            selectionEnd: 100,
          ),
          (text: '72A', offset: 3),
        );
      },
    );

    test('backspaceRouteSearchText deletes preceding char or range and returns null at start', () {
      expect(backspaceRouteSearchText('72A'), (text: '72', offset: 2));
      expect(
        backspaceRouteSearchText('72X', selectionStart: 2, selectionEnd: 2),
        (text: '7X', offset: 1),
      );
      expect(
        backspaceRouteSearchText('79X', selectionStart: 2, selectionEnd: 1),
        (text: '7X', offset: 1),
      );
      expect(
        backspaceRouteSearchText('', selectionStart: 0, selectionEnd: 0),
        isNull,
      );
      expect(
        backspaceRouteSearchText('72', selectionStart: 0, selectionEnd: 0),
        isNull,
      );
      expect(
        backspaceRouteSearchText('', selectionStart: -1, selectionEnd: -1),
        isNull,
      );
    });
  });
}
