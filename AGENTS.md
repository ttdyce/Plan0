# Plan 0

Flutter Hong Kong bus ETA tracker for **Android and iOS** only (originally ported from HKBusTracker).

## Overview & Conventions

- **App name & IDs**: **Plan 0** (`com.ttdyce.plan0` on Android and iOS; Dart package `plan0`).
- **UI language**: Traditional Chinese (繁體中文) for all user-facing strings.
- **API**: Public HTTPS KMB/LWB ETA API (`https://data.etabus.gov.hk/v1/transport/kmb`), no credentials or backend.
- **Dependencies**: `http` for networking, `path_provider` for file-backed daily metadata caching, `shared_preferences` for home pin persistence, `geolocator` for foreground location lookups/streams, `google_maps_flutter` for interactive route stop maps, and `material_ui` / `cupertino_ui` for Material/Cupertino widgets alongside Flutter's built-in localization, state, and navigation—no external state-management packages.

## Project Structure

```
lib/
├── main.dart                             # App entry point, Material 3 themes, localization
├── models.dart                           # BusRoute, BusStop, RouteStop, BusArrival, Catalog, PinnedRoute, keypad helpers
├── bus_service.dart                      # KMB API client and daily Hong Kong calendar caching
├── home_store.dart                       # Persistent ChangeNotifier store for pinned stops and routes
├── location_service.dart                   # Foreground when-in-use Geolocator wrapper and position stream
├── haptics.dart                          # Haptic feedback helpers (AppHaptics)
├── theme.dart                            # BusTrackerTheme light/dark color tokens
├── screens/
│   ├── tracker_shell.dart                # TrackerShell tabbed container and shared clear-all/navigation actions
│   ├── nearby_screen.dart                # NearbyScreen showing nearby stops and live ETAs
│   ├── home_screen.dart                  # HomeScreen showing pinned stops/routes, reorder, and dismiss
│   ├── search_screen.dart                # SearchScreen with custom keypad filtering and route pinning
│   ├── route_details_screen.dart         # RouteDetailsScreen with initial stop scroll positioning
│   ├── route_stops_map_screen.dart       # Google Maps view of route stops with opt-in battery-safe tracking
│   └── route_stop_picker_screen.dart     # Two-step route and stop picker for adding home pins
└── widgets/
    ├── bus_ui.dart                       # Shared leaf UI widgets (DataNotice, DataError, RouteBadge, MetaChip, StopCodeBadge, SelectedStopBadge)
    ├── eta_card.dart                     # ETA card with 30s polling and EtaRefreshController
    ├── route_search_keyboard.dart        # Custom route search keypad and TextEditingValue adapters
    └── stop_eta_placeholder.dart         # Placeholder card while positioning long stop lists
test/
├── models_test.dart                      # Pure unit tests for models and search/stop/keypad helpers
├── bus_service_test.dart                 # Pure unit tests for API parsing, filtering, and caching
├── home_store_test.dart                  # Pure unit tests for HomeStore persistence, queuing, and reordering
└── fixtures.dart                         # Deterministic JSON/HTTP/cache/SharedPreferences test fixtures
```

## Development & Testing Flow

- **Do not add or write tests after implementing new features or UI changes** unless the user explicitly asks for them. The user tests every feature manually.
- Follow a lightweight testing philosophy (like VS Code or lighter): keep only small, fast, pure unit tests for core non-UI logic (`lib/models.dart`, `lib/bus_service.dart`, and `lib/home_store.dart`).
- **Never add widget tests (`testWidgets`)**, layout/pixel/rect assertions, theme/color assertions, overflow tests, or complex timer/animation/mock-UI orchestration tests.
- **Default verification after changes**: run `flutter analyze` (and format edited files with `dart format` as needed).
- Run `flutter test` only when modifying `lib/models.dart`, `lib/bus_service.dart`, or `lib/home_store.dart` (or when fixing a broken existing unit test).
- Do not run full simulator or APK builds (`flutter build ios`, `flutter build apk`) on routine edits unless asked or when native/platform configuration changed.
