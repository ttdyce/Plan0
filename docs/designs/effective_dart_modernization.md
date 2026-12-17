# HKBusTracker Universal: Effective Dart & Code-Hygiene Modernization

*   **Author**: ttdyce
*   **Status**: Proposed
*   **Date**: 2026-12-06

--------------------------------------------------------------------------------

## Overview

`HKBusTracker_universal` is a Traditional Chinese Android and iOS Flutter app for tracking Hong Kong KMB and Long Win (LWB) bus arrivals using the public HTTPS KMB ETA API. It keeps dependencies minimal (`http`, `path_provider`, `shared_preferences`, `material_ui`, `cupertino_ui`), caches daily route/stop metadata as files under the platform cache directory (with catalog JSON decode/encode offloaded via `Isolate.run` and concurrent `route/` + `stop/` HTTP fetches), persists user-pinned stops and routes in `SharedPreferences`, and verifies core non-UI logic with fast pure-Dart unit tests while UI flows are tested manually.

The project already uses current Dart 3.13 and Flutter idioms (`sdk: ^3.13.3`, decoupled `material_ui`/`cupertino_ui`, records, pattern matching, switch expressions, null-aware collection elements, private named parameters, and `Object?`-typed JSON). Rather than rewriting working architecture or adopting third-party frameworks, this design establishes an automated Effective Dart static-analysis baseline, updates project documentation to match the shipped app, fixes data-safety and resource defects in core non-UI modules, and removes duplicated leaf UI components and keypad editing logic.

## The Problem

Static review of the workspace identified four reliability and maintenance gaps:

1.  **Bookmark data-loss risk and missing tests in local home persistence**: `HomeStore` loads `hk_bus_tracker.v1.home_customization` asynchronously at startup, while screens outside `HomeScreen` allow pinning before load completes. A pre-load mutation sets an internal mutated flag and immediately writes only the new item to disk, causing `_loadInternal()` to skip reading previously saved bookmarks and overwrite them. Separately, a `FormatException` while decoding saved home customization clears and deletes all saved pins with only a `debugPrint` log and no user warning; `HomeStore` also catches `PlatformException` but not `MissingPluginException`, and `lib/home_store.dart` has zero unit tests.
2.  **Unchecked Effective Dart and static-type drift**: `analysis_options.yaml` enables only the default `package:flutter_lints/flutter.yaml` without `strict-casts`, `strict-inference`, `strict-raw-types`, or targeted Effective Dart lints (`unawaited_futures`, `discarded_futures`, `comment_references`, `avoid_dynamic_calls`). Without analyzer enforcement, silent type-inference holes, discarded futures in synchronous callbacks, and stale doc references can slip in unnoticed.
3.  **Resource, ownership, and waste defects in core non-UI code**: `_BusTrackerAppState.dispose()` closes an injected `BusService` even when the caller owns it; `BusService._cached()` eagerly reads cache files from disk and runs `decodeCache` (spawning `Isolate.run` for `catalog.json`) even when `forceRefresh: true`; and `lib/models.dart` constructs new `RegExp` objects for every route and stop during catalog parsing (over 8,000 compilations per load, duplicating `BusService._validRouteNumber`).
4.  **Documentation drift and UI copy-paste duplication**:
    *   `README.md` is internally contradictory: lines 8–9 and 23 still claim hardcoded four-stop "計劃 0" presets with no bookmark persistence, while lines 41–46 already document `path_provider`, `Isolate.run`, and `home_store.dart`; its dependency list omits `material_ui` and `cupertino_ui`, and its test list omits `home_store_test.dart`.
    *   `AGENTS.md` already documents `path_provider` and `shared_preferences` home pin persistence in its overview, but omits `material_ui`/`cupertino_ui`, `home_store.dart`, `haptics.dart`, `route_stop_picker.dart`, and `home_store_test.dart` from its project tree and testing flow.
    *   In the UI layer, `lib/widgets/route_stop_picker.dart` (784 lines) places two full `Scaffold` screens inside `lib/widgets/` while `lib/screens.dart` (1,972 lines) imports it and defines shared leaf widgets (`DataNotice`, `DataError`, `_RouteBadge`, `_MetaChip`). Avoiding a circular import led to verbatim copies of 6 leaf components and keypad editing methods across four files, alongside an unused `EtaCard.refreshTrigger` parameter and a `+1`/`-1` reorder-index workaround between `HomeScreen` and `HomeStore`.

The proposed solution keeps the SDK-only architecture, `hk_bus_tracker.v1.home_customization` schema, and file-backed cache format intact while closing all four gaps across incremental, buildable phases.

## Goals

*   **Automated Effective Dart & strict type guardrails**: Enable `strict-casts`, `strict-inference`, `strict-raw-types`, `unawaited_futures`, `discarded_futures`, `comment_references`, and `avoid_dynamic_calls` in `analysis_options.yaml` with zero analyzer diagnostics across `lib/` and `test/`.
*   **Accurate project and contract documentation**: Fix stale sections in `README.md` and `AGENTS.md` (preserving existing `path_provider` and `Isolate.run` documentation), add concise `///` API docs on non-obvious public contracts (`models.dart`, `bus_service.dart`, `home_store.dart`, `EtaCard`), and add brief "why" comments on non-obvious runtime invariants (`_RouteStopsList` scroll positioning, `ScrollCacheExtent.pixels(0)`, and `material_ui`/`cupertino_ui` localization `hide` imports).
*   **Safe local bookmark persistence and coverage**: Protect `HomeStore` against cold-start bookmark overwrites at both the store layer (`await load()` before mutating) and the UI layer (disabling pin controls until `homeStore.loaded`), surface a Traditional Chinese warning when corrupt saved home data is reset, catch `MissingPluginException` alongside `PlatformException`, normalize `HomeStore` reorder indices to post-removal targets, and add fast pure-Dart unit tests (`test/home_store_test.dart`).
*   **Non-UI ownership and waste cleanup**: Guard `BusService.close()` ownership in `_BusTrackerAppState.dispose()`, defer `file.readAsBytes()` and `decodeCache()` in `BusService._cached()` until `on BusDataException` fallback when `forceRefresh: true`, and share hoisted `RegExp` instances between `lib/models.dart` and `lib/bus_service.dart`.
*   **Leaf UI deduplication and screen organization without behavioral change**: Relocate `route_stop_picker.dart` and split `lib/screens.dart` into `lib/screens/` above a leaf-only `lib/widgets/bus_ui.dart` for the 6 duplicated leaf widgets (`DataNotice`, `DataError`, `RouteBadge`, `MetaChip`, `StopCodeBadge`, `SelectedStopBadge`), move pure string/offset keypad edit helpers into `lib/models.dart` (tested in `test/models_test.dart` with thin `TextEditingValue` adapters in `lib/widgets/route_search_keyboard.dart`), and remove unused `EtaCard.refreshTrigger`, preserving KMB/LWB accents, `ValueKey`s, and separate screen lifecycles.

## Non-Goals

*   **No third-party framework or codegen rewrite**: Do not introduce `go_router`, `intl`/ARB localization codegen, `freezed`, `provider`/`get_it`, `package:checks`, Widget Previews, or multi-layer `data/domain/ui` folder trees.
*   **No primary-constructor retrofit sweep**: Do not rewrite existing working constructors in `models.dart`, `theme.dart`, or widgets into Dart 3.13 primary/concise constructors.
*   **No merging of `SearchScreen` and `RouteStopPickerScreen` lifecycles**: Keep their `TextEditingController` ownership, focus handling, and navigation flows separate (no shared `RouteSearchBody` wrapper).
*   **No per-entry JSON salvage or new warning-dismissal UI in `HomeStore`**: Keep full reset + user-visible `_warning` on corrupt JSON, cleared automatically by `_drainSaves()` on the next successful save.
*   **No global `public_member_api_docs` lint**: Do not require boilerplate doc comments on private app screens, widgets, or self-explanatory helpers in a `publish_to: 'none'` package.
*   **No schema breaking changes, background cache sweeping, visual redesign, or widget tests**: Keep `hk_bus_tracker.v1.home_customization` and `<cacheDir>/hk_bus_tracker_v1/*.json` byte-compatible, do not add background `stops_*.json`/`.tmp` pruning, keep UI appearance and gestures unchanged, and do not add `testWidgets` tests.

## Open Questions

None.

## Critical User Journeys (CUJs)

### CUJ 1: Cold-Start Pinning Preserves Existing Bookmarks

*   **Given**: A returning user has saved pinned stops and routes in `hk_bus_tracker.v1.home_customization`, and opens the app while `HomeStore.load()` is still reading `SharedPreferences`.
*   **When**: The user navigates immediately to Search, Route Details, or Stop Selection (or a caller invokes a `HomeStore` mutation before `load()` finishes).
*   **Then**: UI pin controls remain disabled until `homeStore.loaded` is `true`, and `HomeStore` serializes any programmatic mutation behind `await load()`. Existing saved pins are never overwritten, and subsequent pin actions persist the complete combined set.

### CUJ 2: Corrupt Home Customization Fails Explicitly

*   **Given**: The stored `hk_bus_tracker.v1.home_customization` payload on disk contains invalid JSON or a malformed entry.
*   **When**: The app launches and `HomeStore.load()` parses the stored payload.
*   **Then**: The corrupt entry is cleared without crashing, `HomeStore.warning` exposes a Traditional Chinese notice surfaced on `HomeScreen` and `_StopSelectionScreen`, and the next successful save clears the warning automatically.

### CUJ 3: Forced Catalog Refresh Avoids Wasted Disk Read and Isolate Decode While Keeping Stale Fallback

*   **Given**: A cached `catalog.json` file (valid or corrupt) exists under `<cacheDir>/hk_bus_tracker_v1/`.
*   **When**: The user triggers a manual refresh (`forceRefresh: true`).
*   **Then**: If the network fetch succeeds, `BusService._cached()` overwrites the cache file atomically without calling `file.readAsBytes()` or spawning `Isolate.run` to decode the previous cache; if the network fetch throws `BusDataException`, `_cached()` lazily reads and decodes the cached file to return stale data with a warning (or deletes a corrupt file and rethrows the original network `BusDataException`).

### CUJ 4: Effective Dart & Core Non-UI Verification Pass

*   **Given**: Strict analyzer modes (`strict-casts`, `strict-inference`, `strict-raw-types`) and targeted Effective Dart lints (`unawaited_futures`, `discarded_futures`, `comment_references`, `avoid_dynamic_calls`) are configured in `analysis_options.yaml`, and pure-Dart unit tests cover `models.dart`, `bus_service.dart`, and `home_store.dart`.
*   **When**: A developer runs `flutter analyze`, `dart format --output=none --set-exit-if-changed lib test`, and `flutter test`.
*   **Then**: All three commands exit 0 with zero diagnostics, and no `testWidgets` tests or widget-library imports are added to `test/`.

### CUJ 5: Deduplicated UI Components Preserve Layout, LWB Accent, and Keypad Behavior

*   **Given**: Shared leaf widgets (`DataNotice`, `DataError`, `RouteBadge`, `MetaChip`, `StopCodeBadge`, `SelectedStopBadge`) and pure keypad edit helpers are consolidated, and unused `EtaCard.refreshTrigger` is removed.
*   **When**: The user exercises Home (edit, upward/downward drag-reorder, swipe-to-remove + undo), Search (custom keypad show/hide and tab switching), Stop Picker (search, select stops, tap `完成`), and Route Details (initial stop scroll position, KMB red vs. LWB orange cards and `所選站點` badges) in light and dark themes.
*   **Then**: Visual layout, KMB/LWB accents, `ValueKey`s, haptics, and keyboard focus/dismissal match prior behavior.

## Technical Plan (Architecture)

### 1. Strict One-Way Module Dependency Architecture

Relocating `lib/widgets/route_stop_picker.dart` into `lib/screens/` fixes inverted layering (full screens inside `lib/widgets/`), extracting shared leaf components into `lib/widgets/bus_ui.dart` removes copy-paste duplication caused by circular-import avoidance, and splitting `lib/screens.dart` (1,972 lines) into per-screen files under `lib/screens/` improves file-size navigability:

```text
                         lib/main.dart (BusTrackerApp)
                                       │
                                       ▼
  ┌─────────────────────────────────────────────────────────────────────────┐
  │                             lib/screens/                                │
  │  tracker_shell.dart ─► home_screen.dart ─► route_stop_picker_screen.dart│
  │                    ├─► search_screen.dart                               │
  │                    ├─► route_details_screen.dart                        │
  │                    └─► route_stop_picker_screen.dart                    │
  └──────────────────┬─────────────────────────────────┬────────────────────┘
                     │                                 │
                     ▼                                 ▼
  ┌────────────────────────────────┐   ┌────────────────────────────────────┐
  │          lib/widgets/          │   │         Core Non-UI Layer          │
  │  bus_ui.dart (leaf widgets)    │   │  bus_service.dart  home_store.dart │
  │  eta_card.dart                 │──►│  models.dart       haptics.dart    │
  │  stop_eta_placeholder.dart     │   │  theme.dart                        │
  │  route_search_keyboard.dart    │   └────────────────────────────────────┘
  └────────────────────────────────┘
```

### 2. Shared Leaf UI Components & Pure Keypad Helpers

*   **`lib/widgets/bus_ui.dart`**: Leaf-only widget module (importing only `../theme.dart` and `package:material_ui/material_ui.dart`) consolidating the 6 stateless components currently duplicated across `screens.dart`, `route_stop_picker.dart`, `eta_card.dart`, and `stop_eta_placeholder.dart`:
    *   `DataNotice` and `DataError` (replacing `_PickerNotice` and `_PickerError`).
    *   `RouteBadge` (replacing `_RouteBadge`, `_PickerRouteBadge`, and `EtaCard`'s `_RouteBadge`, supporting KMB/LWB accent colors and a compact variant for `EtaCard`).
    *   `MetaChip` (replacing `_MetaChip` and `_PickerMetaChip`).
    *   `StopCodeBadge` and `SelectedStopBadge` (replacing private copies in `route_stop_picker.dart`, `eta_card.dart`, and inline copies in `stop_eta_placeholder.dart`, with `SelectedStopBadge` accepting an optional accent color so `EtaCard` retains Long Win orange highlighting).
    *   All leaf widgets read `Theme.of(context)` / `BusTrackerTheme.of(context)` internally and use Flutter's standard `super.key` rather than custom key parameters.
*   **Pure keypad text-editing helpers (`lib/models.dart` + `lib/widgets/route_search_keyboard.dart`)**: Co-locate pure string/selection-offset helpers (`insertRouteSearchText`, `backspaceRouteSearchText`) alongside `Catalog.validNextCharacters` in `lib/models.dart` so cursor/selection math stays 100% pure Dart and unit-testable in `test/models_test.dart`. `lib/widgets/route_search_keyboard.dart` exposes thin `TextEditingValue` adapter wrappers consumed by `SearchScreen` and `RouteStopPickerScreen` while keeping both screens' outer focus and controller lifecycles independent.
*   **`lib/widgets/eta_card.dart`**: Remove unused `EtaCard.refreshTrigger` and its listener/lifecycle branches; all callers continue using `EtaRefreshController`.

### 3. Persistence Safety, Lifecycle Ownership & Reorder Normalization

*   **Existing `HomeStore` contract & defense-in-depth cold-start safety (`lib/home_store.dart` + screens)**: `HomeStore` persists `_pinnedStops` and `_pinnedRoutes` under `hk_bus_tracker.v1.home_customization`, supports bulk undo via `restoreAll`, and coalesces disk writes in `_drainSaves()` (which clears `_warning` on the next successful save). To eliminate the cold-start overwrite race:
    *   **Store layer**: Remove the internal `_mutated` flag that skipped disk hydration; serialize every public mutation method behind `await load()` (and an internal operation chain) so programmatic callers cannot overwrite unread disk state. Catch `MissingPluginException` alongside `PlatformException` in load and save paths.
    *   **UI layer**: Gate all four non-Home pin controls (`SearchScreen` route pin, `RouteDetailsScreen` AppBar pin, `_RouteStopsList` stop pin, and `_StopSelectionScreen` stop toggle) on `homeStore.loaded` with disabled visual styling so users never see stale unpinned icons before disk load completes.
*   **Explicit corrupt-data notice (`lib/home_store.dart`)**: When `_loadInternal()` catches `FormatException`, clear the corrupt key as before and set a Traditional Chinese `HomeStore.warning` (surfaced by `HomeScreen` and `_StopSelectionScreen`, and cleared automatically on the next successful save). Fold any `PlatformException` / `MissingPluginException` from `preferences.remove` into `_warning`.
*   **Post-removal reorder normalization (`lib/home_store.dart` + `lib/screens/home_screen.dart`)**: Change `HomeStore.reorderStops` and `HomeStore.reorderRoutes` to accept post-removal target indices directly (matching `SliverReorderableList.onReorderItem`), document the contract via `///` comments, and delete `HomeScreen._toStoreReorderIndex`.
*   **Injected service ownership (`lib/main.dart`)**: Close `_service` in `_BusTrackerAppState.dispose()` only when `widget.service == null`, matching the existing `widget.homeStore == null` guard.

### 4. `BusService` & `models.dart` Waste Cleanup

*   **Shared hoisted regex patterns (`lib/models.dart` + `lib/bus_service.dart`)**: Export one shared top-level `final RegExp` (`routeNumberPattern`) from `lib/models.dart` and hoist `_stopIdPattern` to top-level `final`. Reuse `routeNumberPattern` in `BusService._routeStopsFileName`, removing the duplicate `_validRouteNumber` field.
*   **Lazy `forceRefresh` fallback in file-backed `BusService._cached()` (`lib/bus_service.dart`)**: Extract a private `_readCached()` helper encapsulating `file.readAsBytes()`, `decodeCache()`, and corrupt-file deletion (`file.delete()`). When `forceRefresh: false`, call `_readCached()` upfront as today to return valid same-day caches. When `forceRefresh: true`, skip `_readCached()` before `fetch()` and invoke it lazily only inside `on BusDataException`; if the lazily-read file is corrupt (`FormatException`), delete it (logging any `FileSystemException` on delete) and rethrow the original network `BusDataException`. Existing concurrent `Future.wait` fetches and `Isolate.run` catalog codec remain untouched.

### 5. Effective Dart Guardrails, Pure-Dart Unit Tests & Documentation

*   **`analysis_options.yaml`**: Enable `strict-casts: true`, `strict-inference: true`, `strict-raw-types: true` under `analyzer.language`, and `unawaited_futures`, `discarded_futures`, `comment_references`, and `avoid_dynamic_calls` under `linter.rules` (leaving `public_member_api_docs` disabled).
*   **Pure-Dart unit tests (`test/models_test.dart`, `test/bus_service_test.dart`, `test/home_store_test.dart`)**: Add `test/home_store_test.dart` (reusing `test/fixtures.dart`) covering `PinnedRoute` JSON compatibility, pre-load mutation serialization, corrupt-JSON warning & recovery, `MissingPluginException` handling, and post-removal reordering. Add pure-Dart keypad edit helper tests to `test/models_test.dart` and lazy `forceRefresh` file-cache tests to `test/bus_service_test.dart`. Zero `testWidgets` tests are added.
*   **Documentation sync & invariant comments**: Update stale passages in `README.md` and `AGENTS.md` while preserving accurate `path_provider` and `Isolate.run` documentation. Add `///` docs strictly on non-obvious public contracts (key/equality rules, cache/fallback guarantees, persistence/reorder semantics, `EtaCard` lifecycle). Add brief inline "why" comments explaining:
    *   `_RouteStopsList`'s 3-phase positioning sequence (renders invisible `StopEtaPlaceholder`s first to measure exact viewport offsets without firing live ETA requests for intermediate stops, jumps an invisible `ListView.builder` into position, then reveals live `EtaCard`s).
    *   `ScrollCacheExtent.pixels(0)` (prevents off-screen `EtaCard` widgets from mounting and polling).
    *   `flutter_localizations` `hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations` (avoids symbol collisions with `package:material_ui` and `package:cupertino_ui`, which re-export their own localization delegates).

## Alternatives Considered

### Alternative A: Full Third-Party Framework & Codegen Rewrite (`go_router`, `intl` ARB, `freezed`, `provider`/`get_it`, `data/domain/ui` Layers, `package:checks`)

*   **Pros**: Introduces generated localization, declarative URL routing, and formal DI/state layers.
*   **Cons**: Adds runtime dependencies, build/codegen overhead, and boilerplate to an 11-file single-locale Android/iOS app with no reported user-facing regressions, multi-locale needs, or deep-linking requirements.
*   **Reason for Rejection**: Disproportionate dependency and regression cost with no user-facing benefit; conflicts with the project's minimal-dependency architecture in `AGENTS.md`.

### Alternative B: Guardrails and Documentation Only (No Bug Fixes or UI Deduplication)

*   **Pros**: Minimal diff and zero UI verification burden.
*   **Cons**: Leaves the `HomeStore` cold-start bookmark-overwrite race, silent `FormatException` wipe, unconditional `BusService.close()`, wasted `forceRefresh` disk/isolate decode, per-item `RegExp` compilation, and four-file UI duplication unresolved.
*   **Reason for Rejection**: Bookmark data-loss bugs and circular-import-avoidance duplication justify expanding scope beyond config and docs alone.

### Alternative C: Guardrails, Docs, and Non-UI Fixes Only (Defer Screen Split and Leaf Deduplication)

*   **Pros**: Fixes `HomeStore`, `BusService`, and `models.dart` under pure-Dart unit test coverage without editing UI files that lack `testWidgets`.
*   **Cons**: Leaves the 1,972-line multi-screen `lib/screens.dart`, misplaced screens inside `lib/widgets/route_stop_picker.dart`, 6 copy-pasted leaf widgets, duplicated keypad edit logic, and unused `EtaCard.refreshTrigger` in place.
*   **Reason for Rejection**: Addressing leaf widget duplication and screen layering in the same pass eliminates ongoing copy-paste drift while keeping the manual QA checklist bounded.

### Alternative D: Selective Dart 3.13 Primary/Concise Constructor Retrofit

*   **Pros**: Uses newer Dart 3.13 primary constructor syntax on existing data classes and widgets.
*   **Cons**: Splits the codebase across two constructor styles, degrades readability on 8–16 parameter classes (`BusTrackerTheme`, `EtaCard`), adds zero runtime or type safety, and creates unnecessary diff churn on stable models.
*   **Reason for Rejection**: Classic `const` constructors remain idiomatic Effective Dart and avoid stylistic churn without functional gain.

### Alternative E: UI-Only Cold-Start Pin Gating Without Store-Level Load Serialization

*   **Pros**: Prevents users from tapping stale unpinned icons in the UI without modifying `HomeStore` mutation methods.
*   **Cons**: Leaves `HomeStore` itself unprotected against any future screen or programmatic caller mutating before `load()` finishes, and makes cold-start safety impossible to verify in pure-Dart unit tests.
*   **Reason for Rejection**: Data-integrity invariants belong in the store layer; pairing `await load()` inside `HomeStore` with UI `loaded` gating solves both data safety and visual state.

### Alternative F: Per-Entry JSON Salvage & Custom Warning-Dismissal UI in `HomeStore`

*   **Pros**: Retains valid entries if a single stop or route entry inside `hk_bus_tracker.v1.home_customization` is corrupted, and lets users dismiss warnings manually without editing pins.
*   **Cons**: `hk_bus_tracker.v1.home_customization` is written exclusively by `HomeStore` itself via `jsonEncode`; per-entry salvage, partial-vs-total warning copy, and extra dismiss state add parsing and UI complexity for an edge case already covered by full reset + `_warning` + `_drainSaves()` auto-clearing.
*   **Reason for Rejection**: Premature complexity for self-written local storage.

### Alternative G: Keeping `route_stop_picker.dart` in `lib/widgets/` or Leaving `lib/screens.dart` Unsplit

*   **Pros**: Smaller file-move diffs and unchanged import paths for `screens.dart`.
*   **Cons**: Leaves two full `Scaffold` screens inside `lib/widgets/` and keeps a 1,972-line multi-screen file that obscures navigation and screen boundaries.
*   **Reason for Rejection**: Moving `route_stop_picker.dart` and splitting screens into `lib/screens/` establishes a one-way `screens -> widgets` hierarchy and easier navigation.

### Alternative H: Keeping Pre-Removal Reorder Indices in `HomeStore`

*   **Pros**: Keeps existing `HomeStore.reorderStops`/`reorderRoutes` index behavior and `HomeScreen._toStoreReorderIndex` unchanged.
*   **Cons**: Forces `HomeScreen` to add `+1` so `HomeStore` can subtract `-1`, creating a silent off-by-one trap for any direct caller passing post-removal `SliverReorderableList` indices.
*   **Reason for Rejection**: Normalizing `HomeStore` to post-removal target indices removes the workaround and aligns directly with `SliverReorderableList.onReorderItem`.

### Alternative I: Merging `SearchScreen` and `RouteStopPickerScreen` via a Shared `RouteSearchBody`

*   **Pros**: Eliminates ~100 lines of shared `TextField` decoration and `FocusNode` wiring across both search screens.
*   **Cons**: `SearchScreen` (`IndexedStack` + external `TextEditingController` + `widget.active` unfocusing) and `RouteStopPickerScreen` (pushed `Scaffold` + owned `TextEditingController`) have distinct lifecycles; coupling them risks focus/dismissal regressions with zero automated widget tests.
*   **Reason for Rejection**: Preserving independent screen lifecycles avoids high-risk UI regressions while pure edit helpers in `lib/models.dart` eliminate the error-prone cursor math duplication.

### Alternative J: Enabling Global `public_member_api_docs`

*   **Pros**: Guarantees `///` doc comments on every public declaration via `flutter analyze`.
*   **Cons**: Forces over 100 boilerplate comments on private app screens, widgets, and self-explanatory helpers in a `publish_to: 'none'` package that go stale during UI edits.
*   **Reason for Rejection**: Targeted `///` docs on non-obvious public contracts provide higher signal without comment noise.

--------------------------------------------------------------------------------

## Non-Functional Requirements

*   **Backward Compatibility & Storage Integrity**: `hk_bus_tracker.v1.home_customization` (`SharedPreferences`) and `<cacheDir>/hk_bus_tracker_v1/*.json` (`catalog.json`, `stops_*.json`) remain byte-compatible across upgrades with no schema migration required. Legacy `SharedPreferences` cache cleanup (`_cleanupLegacyPreferences()`) stays intact.
*   **Performance & Latency**: Sharing hoisted `RegExp` instances removes over 8,000 redundant regex compilations per catalog decode; deferring `file.readAsBytes()` and `decodeCache()` during `forceRefresh: true` eliminates unnecessary disk I/O and `Isolate.run` spawns when network refresh succeeds.
*   **Rollout & Rollback**: Changes stay within Dart source, unit tests, `analysis_options.yaml`, and Markdown docs under `HKBusTracker_universal/` without modifying native Android/iOS files or `pubspec.yaml`. Rollback is a single `git revert` with no persistent-state side effects.

## Risks & Mitigations

*   **UI regression risk without `testWidgets`**: Splitting `lib/screens.dart` (1,972 lines) and `lib/widgets/route_stop_picker.dart` (784 lines) and extracting 6 leaf widgets touches UI files not covered by automated widget tests.
    *   *Mitigation*: Execute in incremental buildable phases, preserve all `ValueKey`s and KMB/LWB accents, keep `SearchScreen` and `RouteStopPickerScreen` lifecycles separate, and complete the manual iOS/Android Verification Plan checklist.
*   **Pre-load async mutation ordering in `HomeStore`**: Serializing mutations behind `await load()` introduces an async boundary if a programmatic caller fires rapid mutations before `load()` finishes.
    *   *Mitigation*: Chain `HomeStore` mutations through a lightweight internal future queue so concurrent pre-load mutations execute in strict call order, verified deterministically in `test/home_store_test.dart`.
*   **Lazy `forceRefresh` fallback error precedence**: If a manual refresh fails on network and the lazily-read cache file is corrupt and fails `file.delete()` with `FileSystemException`, throwing the delete error would mask the underlying network outage.
    *   *Mitigation*: Inside `forceRefresh` fallback, log any `FileSystemException` on corrupt-file delete via `debugPrint` and rethrow the original network `BusDataException`; verify in `test/bus_service_test.dart`.
*   **Local cache scalability & security boundaries**: Per-route `stops_*.json` files and any orphan `.tmp` files after a hard crash under `<cacheDir>/hk_bus_tracker_v1/` are not actively pruned by the app (relying on OS cache-directory eviction). All API endpoints are public unauthenticated HTTPS endpoints and no PII or credentials are stored locally.
    *   *Mitigation*: Documented as an accepted limit; active cache pruning remains in `Future Improvements` if cache size ever becomes measurable.

## Additional Resources

*   [Effective Dart](https://dart.dev/effective-dart)
*   [AGENTS.md](../../AGENTS.md)
*   [README.md](../../README.md)
*   [API note.md](../../../HKBusTracker/API%20note.md)

## Future Improvements

*   **`EtaCard` scroll debounce & rebuild throttling**: Coalesce rapid scroll-triggered ETA fetches on long stop lists and replace per-card 1 Hz `Timer.periodic` `setState` rebuilds with minute/threshold scheduling or a shared ticker.
*   **Expired `stops_*.json` and orphan `.tmp` pruning**: Periodically sweep expired per-route stop files and stale `.tmp` files under `<cacheDir>/hk_bus_tracker_v1/` during catalog refresh if cache directory size grows noticeably.

--------------------------------------------------------------------------------

## Detailed Implementation Plan

Work is partitioned into five sequential phases. Each phase leaves the repository compiling and passing `flutter analyze` and `flutter test` before starting the next phase.

### Phase 1: Core Non-UI Fixes & Pure-Dart Unit Tests

#### 1. `lib/models.dart` (Modify)

*   **Type / Scope**: Domain Models, JSON Codec & Pure Search Helpers
*   **Rationale & Proposed Changes**:
    *   Hoist `final RegExp routeNumberPattern = RegExp(r'^[A-Z0-9]+$');` (exported for reuse in `lib/bus_service.dart`) and top-level `final RegExp _stopIdPattern = RegExp(r'^[A-F0-9]{16}$');` to eliminate over 8,000 per-item regex compilations per catalog decode.
    *   Add two pure Dart keypad text-editing helpers alongside `Catalog.validNextCharacters`:
        *   `({String text, int offset}) insertRouteSearchText(String text, String insertion, {int? selectionStart, int? selectionEnd})` — clamps valid selections to `[0, text.length]`, defaults invalid/null selections to `text.length`, replaces `[start, end)` with `insertion`, and returns `(text: updated, offset: start + insertion.length)`.
        *   `({String text, int offset})? backspaceRouteSearchText(String text, {int? selectionStart, int? selectionEnd})` — uses the same clamping/fallback rules; returns `null` (signaling a no-op) when `start == 0 && end == 0`, otherwise deletes `[start == end ? start - 1 : start, end)` and returns `(text: updated, offset: deleteFrom)`.
    *   Add concise `///` doc comments on non-obvious public contracts (`JsonObject`, `RouteKey`, `BusDirection`, `BusRoute`, `BusStop`, `RouteStop`, `BusArrival`, `Catalog`, `PinnedRoute` key and equality semantics). Keep JSON schemas unchanged.

#### 2. `lib/bus_service.dart` (Modify)

*   **Type / Scope**: KMB API Client & File-Backed Daily Cache Service
*   **Rationale & Proposed Changes**:
    *   Replace `BusService._validRouteNumber` with `routeNumberPattern` imported from `models.dart`.
    *   Extract a private helper `_readCached<T>(File file, String fileName, FutureOr<CachedData<T>> Function(Uint8List) decodeCache, {bool rethrowDeleteFailure = true})` that reads `file.readAsBytes()`, decodes via `decodeCache`, and on `FormatException` logs via `debugPrint` and deletes `file` (throwing `BusDataException('無法移除已損壞的本機快取。')` on `FileSystemException` when `rethrowDeleteFailure` is `true`, or logging via `debugPrint` when `false`).
    *   In `_cached()`: when `!forceRefresh`, call `_readCached(..., rethrowDeleteFailure: true)` upfront and return if same Hong Kong day. When `forceRefresh` is `true`, skip `_readCached()` before `fetch()`; inside `on BusDataException`, call `_readCached(..., rethrowDeleteFailure: false)` lazily and return stale data with a warning if present, otherwise rethrow the original network `BusDataException`.
    *   Add concise `///` doc comments on `BusDataException`, `CachedData`, and `BusService` cache/fallback guarantees. Preserve existing `path_provider`, `Isolate.run`, and `Future.wait` logic untouched.

#### 3. `lib/home_store.dart` (Modify)

*   **Type / Scope**: Persisted Home Customization Store (Persistence Safety & Error Handling)
*   **Rationale & Proposed Changes**:
    *   Update `load()` line 40 from `Future.value()` to `Future<void>.value()` for `strict-inference`.
    *   Remove `_mutated` and add an internal async serialization chain so every mutation (`toggleStop`, `insertStop`, `removeStop`, `reorderStops`, `toggleRoute`, `insertRoute`, `removeRoute`, `reorderRoutes`, `clearAll`, `restoreAll`) awaits `load()` and runs sequentially without overwriting unread disk pins.
    *   Catch `MissingPluginException` alongside `PlatformException` in `_loadInternal()` and `_drainSaves()`.
    *   On `FormatException` in `_loadInternal()`, clear `_pinnedStops`/`_pinnedRoutes`, set `_warning = '本機主頁設定已損壞並已重設。'` (or `'本機主頁設定已損壞，重設時無法移除舊資料。'` if `preferences.remove(_storageKey)` throws `PlatformException` or `MissingPluginException`), and keep `_drainSaves()` clearing `_warning` automatically on the next successful save.
    *   Add concise `///` doc comments on `HomeStore`'s persistence contract (deferring reorder index normalization to Phase 3 so `HomeScreen` stays in sync).

#### 4. `test/models_test.dart` (Modify)

*   **Type / Scope**: Pure-Dart Unit Tests (`models.dart`)
*   **Rationale & Proposed Changes**: Add pure-Dart unit tests for `insertRouteSearchText` and `backspaceRouteSearchText` covering appending at end, mid-string insertion, range selection replacement, out-of-range and null/invalid selection clamping, and start-of-text backspace no-op (`null` return).

#### 5. `test/bus_service_test.dart` (Modify)

*   **Type / Scope**: Pure-Dart Unit Tests (`BusService`)
*   **Rationale & Proposed Changes**: Add file-backed unit tests for lazy `forceRefresh: true`:
    *   Seed corrupt `catalog.json`, capture `debugPrint` (restoring original in `addTearDown`), run `loadCatalog(forceRefresh: true)` against a succeeding mock HTTP client, and assert zero corrupt-cache discard logs were printed and `catalog.json` was atomically overwritten with valid data.
    *   Seed valid stale `catalog.json`, fail network with HTTP 503 under `forceRefresh: true`, and assert lazy stale fallback returns the cached catalog with warning.
    *   Seed corrupt `catalog.json`, fail network under `forceRefresh: true`, and assert the corrupt file is deleted and the original network `BusDataException` is rethrown.

#### 6. `test/home_store_test.dart` (Create)

*   **Type / Scope**: Pure-Dart Unit Tests (`HomeStore` & `PinnedRoute`)
*   **Rationale & Proposed Changes**: Reuse `test/fixtures.dart` (`testPreferences`, `initialPlan`, `routeJson`, `fixtureCatalog`), call `TestWidgetsFlutterBinding.ensureInitialized()`, and inject via `HomeStore(preferences: prefs)`. Cover:
    *   `PinnedRoute` JSON round-trip, `==`/`hashCode`, and `FormatException` on invalid JSON.
    *   Cold-start mutation serialization (`toggleRoute`/`toggleStop` called before `load()` completes preserves pre-existing pins stored in `hk_bus_tracker.v1.home_customization`).
    *   `load()` and `restoreAll()` deduplication, `toggleStop`/`toggleRoute` boolean return values, `insertStop`/`insertRoute` clamping and duplicate no-op, `removeStop`/`removeRoute`, and `clearAll()`.
    *   Corrupt JSON recovery setting exact `_warning` (`'本機主頁設定已損壞並已重設。'`), deleting the corrupt key, and clearing `_warning` on subsequent save.
    *   `MissingPluginException` / `PlatformException` handling on load/save.

*   **Phase 1 Checkpoint**: `flutter analyze && flutter test` must pass.

---

### Phase 2: Shared Leaf Widgets, Keypad Adapters & `EtaCard` Cleanup

#### 7. `lib/widgets/bus_ui.dart` (Create)

*   **Type / Scope**: Shared Leaf UI Components (No Screen Imports)
*   **Rationale & Proposed Changes**: Create a leaf-only widget module importing `package:material_ui/material_ui.dart` and `../theme.dart` with six stateless widgets using standard `super.key` and reading `Theme.of(context)` / `BusTrackerTheme.of(context)` internally:
    *   `const DataNotice({super.key, required String message})`
    *   `const DataError({super.key, required String message, required VoidCallback onRetry})`
    *   `const RouteBadge({super.key, required String number, Color? accent, bool compact = false})` — defaults `accent` to `tokens.kmbAccent`; uses `horizontal: 10, vertical: 4` when `compact == false` and `horizontal: 10, vertical: 3` with `height: 1.2` when `compact == true`.
    *   `const MetaChip({super.key, required String label})`
    *   `const StopCodeBadge({super.key, required String code})`
    *   `const SelectedStopBadge({super.key, Color? accent})` — defaults `accent` to `tokens.kmbAccent` so `EtaCard` can pass `operatorAccent` (preserving LWB orange).

#### 8. `lib/widgets/route_search_keyboard.dart` (Modify)

*   **Type / Scope**: Custom Route Keypad & Thin `TextEditingValue` Adapters
*   **Rationale & Proposed Changes**: Export two thin adapter functions delegating to `models.dart`:
    *   `TextEditingValue applyRouteSearchInsert(TextEditingValue value, String text)` — calls `insertRouteSearchText` and returns `TextEditingValue(text: result.text, selection: TextSelection.collapsed(offset: result.offset))` (clearing `composing`).
    *   `TextEditingValue applyRouteSearchBackspace(TextEditingValue value)` — calls `backspaceRouteSearchText`; returns `value` verbatim on `null` no-op, otherwise returns `TextEditingValue(text: result.text, selection: TextSelection.collapsed(offset: result.offset))`.
    *   Add concise `///` doc comments on `RouteSearchKeyboard` and both adapters.

#### 9. `lib/widgets/eta_card.dart` (Modify)

*   **Type / Scope**: Live Bus Arrival Card Widget
*   **Rationale & Proposed Changes**:
    *   Remove unused `EtaCard.refreshTrigger` and its listener/update/dispose logic.
    *   Replace private `_RouteBadge`, `_StopCodeBadge`, and `_SelectedStopBadge` with `RouteBadge`, `StopCodeBadge`, and `SelectedStopBadge` imported from `bus_ui.dart`, preserving `ValueKey('eta-route-badge')`, `ValueKey('eta-stop-code-$code')`, `ValueKey('eta-highlighted-stop-badge')`, `accent: operatorAccent`, and `compact: true`.
    *   Add concise `///` doc comments on `EtaCard` polling lifecycle invariants (`EtaRefreshController` already has `///` docs).

#### 10. `lib/widgets/stop_eta_placeholder.dart` (Modify)

*   **Type / Scope**: Lightweight Route-Stop Measurement Placeholder
*   **Rationale & Proposed Changes**: Replace inline stop-code and selected-stop badge containers with `StopCodeBadge` and `SelectedStopBadge` from `bus_ui.dart`. Change `[EtaCard]` on line 6 to inline backticks (`` `EtaCard` ``) so `comment_references` passes without importing `eta_card.dart`.

*   **Phase 2 Checkpoint**: `flutter analyze && flutter test` must pass.

---

### Phase 3: Screen Split, Cold-Start Pin Gating, Reorder Sync & Ownership Fix

#### 11. `lib/home_store.dart` & `test/home_store_test.dart` (Modify — Reorder Normalization)

*   **Type / Scope**: Reorder Contract Normalization & Tests
*   **Rationale & Proposed Changes**: Update `HomeStore.reorderStops` and `HomeStore.reorderRoutes` to accept post-removal target indices directly (`targetIndex = newIndex.clamp(0, length - 1)`), removing the pre-removal `if (targetIndex > oldIndex) targetIndex -= 1` adjustment and documenting the post-removal contract via `///` comments. Add unit tests in `test/home_store_test.dart` covering upward moves, downward moves, `0 -> length - 1`, `length - 1 -> 0`, out-of-bounds `oldIndex`, no-op `oldIndex == newIndex`, and `newIndex` clamping.

#### 12. `lib/main.dart` (Modify)

*   **Type / Scope**: Application Entry Point & Dependency Ownership
*   **Rationale & Proposed Changes**: Guard `_service.close()` in `_BusTrackerAppState.dispose()` with `if (widget.service == null)`. Update screen import from `screens.dart` to `screens/tracker_shell.dart`. Add a one-line comment explaining that `flutter_localizations` hides `GlobalMaterialLocalizations` and `GlobalCupertinoLocalizations` because `material_ui` and `cupertino_ui` export their own delegates.

#### 13. `lib/screens/tracker_shell.dart` (Create)

*   **Type / Scope**: Root Navigation Shell Screen (Split from `lib/screens.dart`)
*   **Rationale & Proposed Changes**: Extract `TrackerShell` importing `home_screen.dart`, `search_screen.dart`, `route_details_screen.dart`, `route_stop_picker_screen.dart`, and `../widgets/bus_ui.dart` (`DataError`). Preserve existing `push<void>` and `showDialog<bool>` calls, type `MaterialPageRoute<void>` and `Navigator.of(context).pop<bool>(false/true)`, and wrap `_openRoute(...)` callbacks (`onOpenRoute`) in `unawaited(...)` for `discarded_futures`.

#### 14. `lib/screens/home_screen.dart` (Create)

*   **Type / Scope**: Pinned Stops & Routes Home Screen (Split from `lib/screens.dart`)
*   **Rationale & Proposed Changes**: Extract `HomeScreen` importing `route_stop_picker_screen.dart` and `../widgets/bus_ui.dart` (`DataNotice`, `RouteBadge`, `MetaChip`). Delete `_toStoreReorderIndex` and pass `SliverReorderableList.onReorderItem`'s `newIndex` directly to `homeStore.reorderStops`/`reorderRoutes`. Type `MaterialPageRoute<void>`. Add a one-line "why" comment on `ScrollCacheExtent.pixels(0)` explaining that it prevents off-screen `EtaCard` widgets from polling.

#### 15. `lib/screens/search_screen.dart` (Create)

*   **Type / Scope**: Route Prefix Search Screen (Split from `lib/screens.dart`)
*   **Rationale & Proposed Changes**: Extract `SearchScreen` importing `../widgets/bus_ui.dart` (`DataNotice`, `RouteBadge`, `MetaChip`) and `../widgets/route_search_keyboard.dart` (`RouteSearchKeyboard`, `applyRouteSearchInsert`, `applyRouteSearchBackspace`). Keep `IndexedStack` `widget.active` unfocusing intact. Inside the existing `ListenableBuilder`, gate each route card's pin `IconButton` on `widget.homeStore.loaded` (`onPressed: loaded ? () => unawaited(_togglePinRoute(route)) : null`) and pass `color: !loaded ? null : (pinned ? tokens.kmbAccent : tokens.textSecondary)` so disabled icons dim automatically.

#### 16. `lib/screens/route_details_screen.dart` (Create)

*   **Type / Scope**: Route Stops & Initial-Scroll Details Screen (Split from `lib/screens.dart`)
*   **Rationale & Proposed Changes**: Extract `RouteDetailsScreen` and `_RouteStopsList` importing `../widgets/bus_ui.dart` (`DataNotice`, `DataError`, `RouteBadge`, `MetaChip`). Gate both the AppBar route-pin `IconButton` and per-stop pin `IconButton`s on `widget.homeStore.loaded` (passing `color: !loaded ? null : ...` on per-stop icons so disabled icons dim). Add concise "why" comments on `_RouteStopsList`'s 3-phase measurement-and-jump positioning and `ScrollCacheExtent.pixels(0)`.

#### 17. `lib/screens/route_stop_picker_screen.dart` (Create)

*   **Type / Scope**: Add-Stop Picker & Stop Selection Flow (Relocated from `lib/widgets/route_stop_picker.dart`)
*   **Rationale & Proposed Changes**: Relocate `RouteStopPickerScreen` and `_StopSelectionScreen` into `lib/screens/`. Replace `_PickerNotice`, `_PickerError`, `_PickerRouteBadge`, `_PickerMetaChip`, and `_PickerStopCodeBadge` with shared widgets from `../widgets/bus_ui.dart`. Replace duplicated `_insert`/`_backspace` with `applyRouteSearchInsert`/`applyRouteSearchBackspace`. Type `MaterialPageRoute<bool>`, `Navigator.of(context).pop<void>()`, and `pop<bool>(true)`, and wrap `onTap: () => unawaited(_openStopSelection(route))` for `discarded_futures`. In `_StopSelectionScreen`, keep `widget.homeStore.warning` rendered via `DataNotice` (`RouteStopPickerScreen` continues rendering `catalog.warning` only), gate stop-toggle `InkWell.onTap` on `widget.homeStore.loaded`, and wrap the trailing status `Row` (`加入`/`已加入`) in `Opacity(opacity: loaded ? 1 : 0.45)` when disabled.

#### 18. `lib/screens.dart` & `lib/widgets/route_stop_picker.dart` (Delete)

*   **Type / Scope**: Superseded Multi-Screen File & Relocated Screen File
*   **Rationale & Proposed Changes**: Delete `lib/screens.dart` and `lib/widgets/route_stop_picker.dart` once Phase 3 replacements are wired.

*   **Phase 3 Checkpoint**: `flutter analyze && flutter test` must pass.

---

### Phase 4: Strict Analyzer & Lint Guardrails

#### 19. `analysis_options.yaml` & `test/bus_service_test.dart` (Modify)

*   **Type / Scope**: Static Analysis Config & Mechanical Strict-Inference Fixes
*   **Rationale & Proposed Changes**:
    *   Enable `strict-casts: true`, `strict-inference: true`, and `strict-raw-types: true` under `analyzer.language`, plus `unawaited_futures`, `discarded_futures`, `comment_references`, and `avoid_dynamic_calls` under `linter.rules` (keeping `public_member_api_docs` disabled).
    *   Add explicit type arguments on the untyped empty literals in `test/bus_service_test.dart` (`{'data': <String, Object?>{}}`, `<Object?>[]`, `<String, Object?>{}` at lines 76, 202, 286, 635, 637 and `setUp` `<String, Object>{}`) plus any remaining mechanical strict-mode diagnostics flagged by `flutter analyze`.

*   **Phase 4 Checkpoint**: `flutter analyze && dart format --output=none --set-exit-if-changed lib test && flutter test` must exit 0.

---

### Phase 5: Documentation Sync

#### 20. `README.md` (Modify)

*   **Type / Scope**: Project Documentation
*   **Rationale & Proposed Changes**: Preserve existing accurate documentation of `path_provider` file-backed daily caches (`catalog.json`, per-route stop JSON files) and `Isolate.run` catalog decoding (lines 41–47). Replace the contradictory "What is ported" statements (lines 8–9 and 23 claiming hardcoded "計劃 0" presets and no bookmark persistence) with accurate descriptions of customizable pinned stops/routes in `HomeStore`, `RouteStopPickerScreen`, and `RouteSearchKeyboard`; note `material_ui` and `cupertino_ui`; and add `test/home_store_test.dart` to the unit test list.

#### 21. `AGENTS.md` (Modify)

*   **Type / Scope**: Repository Conventions Guide
*   **Rationale & Proposed Changes**: Preserve existing `path_provider` and `shared_preferences` descriptions in Overview & Conventions while adding `material_ui` and `cupertino_ui`. Update Project Structure to list `lib/home_store.dart`, `lib/haptics.dart`, `lib/screens/` (`tracker_shell.dart`, `home_screen.dart`, `search_screen.dart`, `route_details_screen.dart`, `route_stop_picker_screen.dart`), `lib/widgets/bus_ui.dart`, `PinnedRoute` in `models.dart`, and `test/home_store_test.dart`. Update Development & Testing Flow to include `lib/home_store.dart` alongside `lib/models.dart` and `lib/bus_service.dart` under `flutter test`, preserving the no-widget-test policy.

### Verification Plan

*   **Static Analysis & Formatting**:
    *   `flutter analyze` — must exit 0 with zero errors, warnings, or lint infos across `lib/` and `test/`.
    *   `dart format --output=none --set-exit-if-changed lib test` — must exit 0 (no formatting diffs across `lib/` and `test/`).
*   **Unit Tests**:
    *   `flutter test` — must pass all tests in `test/models_test.dart`, `test/bus_service_test.dart`, and `test/home_store_test.dart` with zero `testWidgets` tests and zero `material_ui` imports in `test/`.
*   **Manual E2E / UI Verification (iOS Simulator / Android Emulator)**:
    *   **Cold-start bookmark safety**: Cold-start pre-load mutation serialization is verified deterministically in `test/home_store_test.dart`; manually verify app restart persistence after pinning routes/stops from Search, Route Details, and Stop Selection (and optionally verify disabled pin styling via a temporary debug delay).
    *   **Corrupt home recovery**: Seed invalid JSON into `hk_bus_tracker.v1.home_customization`, launch the app, verify no crash occurs and `HomeScreen` / `_StopSelectionScreen` render the Traditional Chinese `DataNotice` warning, then pin an item and verify the warning clears on save.
    *   **Home interactions**: Test empty state, adding stops via picker, drag-reordering stops and routes both upward and downward (confirming visual order persists across restart), swipe-to-remove + undo, edit mode delete + clear all + undo, and pull-to-refresh.
    *   **Search & Stop Picker keypad**: Verify tapping the search field opens `RouteSearchKeyboard`, digits/letters filter the route list on each tap, backspace/clear preserve cursor behavior, switching away from Search unfocuses the keyboard, and tapping `完成` in Stop Selection returns to Home and closes both picker routes.
    *   **Route Details & Theme fidelity**: Open a pinned stop from Home to confirm the list opens scrolled directly to the selected stop with the `所選站點` badge, confirm KMB red vs. LWB orange accents on both `RouteBadge` and `SelectedStopBadge`, and verify Light and Dark themes.

--------------------------------------------------------------------------------

<!-- Provenance: Indicates initial structural drafting via EGM. -->

*Drafted with EGM*
