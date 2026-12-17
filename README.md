# Plan 0

Hong Kong KMB and Long Win (LWB) bus ETA tracker for **Android and iOS** (Dart package `plan0`, app ID `com.ttdyce.plan0`), originally ported from the [SwiftUI app](../HKBusTracker). Only **Android and iOS** are supported.

## What is ported

- **我的** home screen backed by `shared_preferences` persistence for pinned
  stops and pinned routes, with a multi-step route/stop picker, drag-to-reorder,
  swipe-to-remove with undo, edit mode, and clear-all with undo.
- Case-insensitive route-prefix search with separate directions and service
  variants.
- Numerically ordered stops, Traditional Chinese names, and up to three live ETAs.
- Material 3 rounded cards, system light/dark themes, and Traditional Chinese
  widget localization. KMB red seeds the theme; an API `LWB` company identifier
  selects the original Long Win orange.
- Automatic 30-second ETA refresh, minute countdowns, and the original
  green/yellow/red freshness thresholds. Polling stops when cards are disposed,
  the home tab is hidden, a route page covers it, or the app is backgrounded.
- Loading, empty, retry, refresh-failure and explicitly labelled stale-data states.

The Swift app's Flag/Mute actions and demo cards (`NextBusInfo`) are not ported
here; instead, persistent home pins are stored locally via
[home_store.dart](lib/home_store.dart).

## Run

Install a Flutter SDK satisfying [pubspec.yaml](pubspec.yaml), then:

```bash
cd HKBusTracker_universal
flutter pub get
flutter devices
flutter run -d <device-id>    # An iOS simulator/device or Android emulator/device
```

iOS requires Xcode; Android requires the Android SDK and Java tooling. Both call
the public HTTPS KMB API directly, without credentials or a backend.

## Data and caching

[bus_service.dart](lib/bus_service.dart) uses `http` for portable networking and
`path_provider` for disposable file-backed daily metadata caches (`catalog.json`
and per-route stop JSON files under the platform cache directory), with
catalog JSON decoding/encoding offloaded to a background isolate via
`Isolate.run`. `shared_preferences` is reserved exclusively for user home pins
in [home_store.dart](lib/home_store.dart). `material_ui` and `cupertino_ui` provide
Material and Cupertino widgets alongside Flutter's SDK for localization, state,
and navigation; there is no state-management package.

- Route and stop metadata are saved as one validated, compact snapshot containing
  only the fields this app uses.
- Route-stop lists are fetched on demand and cached separately by route number,
  direction and service type. The unused bulk route-stop download is omitted.
- Each cache expires at the next **Hong Kong calendar day**, independently of
  the other caches. Toolbar refresh bypasses the daily cache.
- Network, HTTP and JSON failures are reported. A valid older metadata cache can
  still be used, with its timestamp and an explicit warning. Bad caches are logged
  and discarded; partial downloads never replace a complete catalog.
- ETAs are never persisted or reused as a daily cache. Responses are filtered by
  route, direction, service type **and stop sequence**, then sorted by `eta_seq`.
  Null and empty ETAs show `--` while keeping service remarks; ETAs at or below 0 minutes show `0 分鐘`, not negative minutes.
- A timestamp query bypasses the API's five-minute HTTP cache for live ETA
  requests.
- Requests have a 20-second timeout. Failed ETA refreshes keep the last successful
  data with a warning; the freshness clock resets only on success.

The first launch needs an internet connection. Offline metadata is not a live ETA
forecast. See the existing [API reference](../HKBusTracker/API%20note.md).

## Development & Validation

Routine check after edits:

```bash
flutter analyze
```

Core logic unit tests (run when changing [models.dart](lib/models.dart),
[bus_service.dart](lib/bus_service.dart), or [home_store.dart](lib/home_store.dart)):

```bash
flutter test
```

Optional platform build checks (when changing native iOS/Android config or before distribution):

```bash
flutter build ios --simulator
flutter build apk --debug
```

Automated tests are intentionally limited to fast, pure-Dart unit tests for
models, parsing, caching, API filtering, and home pin persistence
([models_test.dart](test/models_test.dart),
[bus_service_test.dart](test/bus_service_test.dart), and
[home_store_test.dart](test/home_store_test.dart)) using deterministic JSON and
mocked HTTP/storage. UI, layout, and new features are verified manually on a
simulator or device rather than with widget tests.

Android's main manifest includes Internet access. iOS needs no ATS exception for
the HTTPS API.
Generated launcher icons are still placeholders. Configure your own iOS team and
Android release signing before distributing; no developer-specific iOS team is
checked into this port.
