import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plan0/home_store.dart';
import 'package:plan0/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storageKey = 'plan0.v1.home_customization';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PinnedRoute', () {
    test('round-trips JSON and implements value equality', () {
      final route = BusRoute.fromJson(routeJson.first);
      final pinned = PinnedRoute.fromRoute(route);
      final decoded = PinnedRoute.fromJson(pinned.toJson());

      expect(decoded, pinned);
      expect(decoded.hashCode, pinned.hashCode);
      expect(decoded.routeKey, route.key);
      expect(decoded.key, '72A:O:1');
    });

    test('rejects invalid JSON fields', () {
      for (final invalid in <JsonObject>[
        {'route': '../72A', 'bound': 'O', 'service_type': 1},
        {'route': '72A', 'bound': 'X', 'service_type': 1},
        {'route': '72A', 'bound': 'O', 'service_type': 0},
      ]) {
        expect(() => PinnedRoute.fromJson(invalid), throwsFormatException);
      }
    });
  });

  group('HomeStore', () {
    test('loads deduplicated stops and routes and persists toggles', () async {
      final route72A = BusRoute.fromJson(routeJson[0]);
      final route271 = BusRoute.fromJson(routeJson[4]);
      final prefs = await testPreferences({
        storageKey: jsonEncode({
          'stops': [
            initialPlan[0].toJson(),
            initialPlan[0].toJson(),
            initialPlan[1].toJson(),
          ],
          'routes': [
            PinnedRoute.fromRoute(route72A).toJson(),
            PinnedRoute.fromRoute(route72A).toJson(),
          ],
        }),
      });

      final store = HomeStore(preferences: prefs);
      addTearDown(store.dispose);
      await store.load();

      expect(store.loaded, isTrue);
      expect(store.warning, isNull);
      expect(store.pinnedStops.map((s) => s.key), [
        initialPlan[0].key,
        initialPlan[1].key,
      ]);
      expect(store.pinnedRoutes, [PinnedRoute.fromRoute(route72A)]);
      expect(store.isStopPinned(initialPlan[0]), isTrue);
      expect(store.isRoutePinned(route72A), isTrue);

      expect(await store.toggleRoute(route271), isTrue);
      expect(await store.toggleStop(initialPlan[1]), isFalse);
      expect(store.pinnedStops.map((s) => s.key), [initialPlan[0].key]);
      expect(store.pinnedRoutes, [
        PinnedRoute.fromRoute(route72A),
        PinnedRoute.fromRoute(route271),
      ]);

      final reopened = HomeStore(preferences: prefs);
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.pinnedStops.map((s) => s.key), [initialPlan[0].key]);
      expect(reopened.pinnedRoutes, [
        PinnedRoute.fromRoute(route72A),
        PinnedRoute.fromRoute(route271),
      ]);
    });

    test('serializes pre-load mutations behind initial load without overwriting saved pins', () async {
      final route72A = BusRoute.fromJson(routeJson[0]);
      final route72X = BusRoute.fromJson(routeJson[2]);
      final prefs = await testPreferences({
        storageKey: jsonEncode({
          'stops': [initialPlan[0].toJson()],
          'routes': [PinnedRoute.fromRoute(route72A).toJson()],
        }),
      });

      final store = HomeStore(preferences: prefs);
      addTearDown(store.dispose);
      final loadFuture = store.load();
      final addFuture = store.toggleRoute(route72X);

      await Future.wait([loadFuture, addFuture]);

      expect(store.pinnedStops.map((s) => s.key), [initialPlan[0].key]);
      expect(store.pinnedRoutes, [
        PinnedRoute.fromRoute(route72A),
        PinnedRoute.fromRoute(route72X),
      ]);

      final reloaded = HomeStore(preferences: prefs);
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(reloaded.pinnedStops.map((s) => s.key), [initialPlan[0].key]);
      expect(reloaded.pinnedRoutes, [
        PinnedRoute.fromRoute(route72A),
        PinnedRoute.fromRoute(route72X),
      ]);
    });

    test(
      'supports insert clamping/dedup, remove, clearAll, and restoreAll dedup',
      () async {
        final route72A = BusRoute.fromJson(routeJson[0]);
        final route72X = BusRoute.fromJson(routeJson[2]);
        final pinned72A = PinnedRoute.fromRoute(route72A);
        final pinned72X = PinnedRoute.fromRoute(route72X);
        final prefs = await testPreferences();
        final store = HomeStore(preferences: prefs);
        addTearDown(store.dispose);

        await store.insertStop(10, initialPlan[0]);
        await store.insertStop(0, initialPlan[0]);
        await store.insertStop(-5, initialPlan[1]);
        expect(store.pinnedStops.map((s) => s.key), [
          initialPlan[1].key,
          initialPlan[0].key,
        ]);

        await store.insertRoute(5, pinned72A);
        await store.insertRoute(0, pinned72A);
        await store.insertRoute(1, pinned72X);
        expect(store.pinnedRoutes, [pinned72A, pinned72X]);

        await store.removeStop(initialPlan[1]);
        await store.removeRoute(pinned72A);
        expect(store.pinnedStops.map((s) => s.key), [initialPlan[0].key]);
        expect(store.pinnedRoutes, [pinned72X]);

        await store.clearAll();
        expect(store.isEmpty, isTrue);

        await store.restoreAll(
          [initialPlan[0], initialPlan[0], initialPlan[2]],
          [pinned72A, pinned72A, pinned72X],
        );
        expect(store.pinnedStops.map((s) => s.key), [
          initialPlan[0].key,
          initialPlan[2].key,
        ]);
        expect(store.pinnedRoutes, [pinned72A, pinned72X]);
      },
    );

    test(
      'recovers from corrupt JSON with warning and clears warning on next save',
      () async {
        final route72A = BusRoute.fromJson(routeJson[0]);
        final prefs = await testPreferences({storageKey: '{not valid json'});
        final store = HomeStore(preferences: prefs);
        addTearDown(store.dispose);

        await store.load();

        expect(store.loaded, isTrue);
        expect(store.isEmpty, isTrue);
        expect(store.warning, '本機主頁設定已損壞並已重設。');
        expect(prefs.containsKey(storageKey), isFalse);

        await store.toggleRoute(route72A);
        expect(store.warning, isNull);
      },
    );

    test('surfaces warning when SharedPreferences throws MissingPluginException or PlatformException', () async {
      final missingStore = HomeStore(
        preferencesProvider: () async =>
            throw MissingPluginException('missing test plugin'),
      );
      addTearDown(missingStore.dispose);
      await missingStore.load();
      expect(missingStore.loaded, isTrue);
      expect(missingStore.warning, contains('無法讀取本機主頁設定'));

      final route72A = BusRoute.fromJson(routeJson[0]);
      final platformStore = HomeStore(
        preferencesProvider: () async =>
            throw PlatformException(code: 'io_error', message: 'disk error'),
      );
      addTearDown(platformStore.dispose);
      await platformStore.load();
      expect(platformStore.warning, contains('disk error'));

      await platformStore.toggleRoute(route72A);
      expect(platformStore.warning, contains('無法儲存主頁設定'));
    });

    test(
      'reorderStops uses post-removal target index across bounds and no-ops',
      () async {
        final prefs = await testPreferences();
        final store = HomeStore(preferences: prefs);
        addTearDown(store.dispose);
        await store.load();
        await store.restoreAll(initialPlan, const <PinnedRoute>[]);
        final originalKeys = initialPlan.map((s) => s.key).toList();
        final last = originalKeys.length - 1;

        // Downward: first element to last post-removal index.
        await store.reorderStops(0, last);
        expect(store.pinnedStops.map((s) => s.key), [
          ...originalKeys.sublist(1),
          originalKeys[0],
        ]);

        // Upward: last element back to index 0.
        await store.reorderStops(last, 0);
        expect(store.pinnedStops.map((s) => s.key), originalKeys);

        // Mid-list upward move (index 2 -> 1) and downward move (1 -> 2).
        await store.reorderStops(2, 1);
        expect(store.pinnedStops.map((s) => s.key), [
          originalKeys[0],
          originalKeys[2],
          originalKeys[1],
          originalKeys[3],
        ]);
        await store.reorderStops(1, 2);
        expect(store.pinnedStops.map((s) => s.key), originalKeys);

        // Target index clamping beyond list bounds.
        await store.reorderStops(0, 99);
        expect(store.pinnedStops.map((s) => s.key), [
          ...originalKeys.sublist(1),
          originalKeys[0],
        ]);
        await store.reorderStops(last, -5);
        expect(store.pinnedStops.map((s) => s.key), originalKeys);

        // Out-of-bounds oldIndex and oldIndex == newIndex are no-ops.
        var notifications = 0;
        store.addListener(() => notifications += 1);
        await store.reorderStops(-1, 1);
        await store.reorderStops(originalKeys.length, 0);
        await store.reorderStops(1, 1);
        expect(notifications, 0);
        expect(store.pinnedStops.map((s) => s.key), originalKeys);
      },
    );

    test(
      'reorderRoutes uses post-removal target index across bounds and no-ops',
      () async {
        final prefs = await testPreferences();
        final store = HomeStore(preferences: prefs);
        addTearDown(store.dispose);
        await store.load();

        final r0 = PinnedRoute.fromRoute(BusRoute.fromJson(routeJson[0]));
        final r1 = PinnedRoute.fromRoute(BusRoute.fromJson(routeJson[1]));
        final r2 = PinnedRoute.fromRoute(BusRoute.fromJson(routeJson[2]));
        await store.restoreAll(const <RouteStop>[], [r0, r1, r2]);

        await store.reorderRoutes(0, 2);
        expect(store.pinnedRoutes, [r1, r2, r0]);

        await store.reorderRoutes(2, 0);
        expect(store.pinnedRoutes, [r0, r1, r2]);

        await store.reorderRoutes(0, 10);
        expect(store.pinnedRoutes, [r1, r2, r0]);
        await store.reorderRoutes(2, -1);
        expect(store.pinnedRoutes, [r0, r1, r2]);

        var notifications = 0;
        store.addListener(() => notifications += 1);
        await store.reorderRoutes(-1, 0);
        await store.reorderRoutes(3, 0);
        await store.reorderRoutes(1, 1);
        expect(notifications, 0);
        expect(store.pinnedRoutes, [r0, r1, r2]);
      },
    );
  });
}
