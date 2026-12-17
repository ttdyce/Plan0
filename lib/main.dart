import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
// cupertino_ui and material_ui already export these localization delegates.
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;

import 'bus_service.dart';
import 'home_store.dart';
import 'live_activity_service.dart';
import 'location_service.dart';
import 'screens/tracker_shell.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BusTrackerApp());
}

class BusTrackerApp extends StatefulWidget {
  const BusTrackerApp({
    super.key,
    this.service,
    this.homeStore,
    this.locationService,
    this.liveActivityController,
  });

  final BusService? service;
  final HomeStore? homeStore;
  final LocationService? locationService;
  final LiveActivityController? liveActivityController;

  @override
  State<BusTrackerApp> createState() => _BusTrackerAppState();
}

class _BusTrackerAppState extends State<BusTrackerApp> {
  late final BusService _service;
  late final HomeStore _homeStore;
  late final LocationService _locationService;
  late final LiveActivityController _liveActivityController;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? BusService();
    _homeStore = widget.homeStore ?? HomeStore();
    _locationService = widget.locationService ?? const LocationService();
    _liveActivityController =
        widget.liveActivityController ??
        LiveActivityController(service: _service);
    unawaited(_homeStore.load());
    unawaited(_liveActivityController.init());
  }

  @override
  void dispose() {
    if (widget.liveActivityController == null) {
      _liveActivityController.dispose();
    }
    if (widget.homeStore == null) {
      _homeStore.dispose();
    }
    if (widget.service == null) {
      _service.close();
    }
    super.dispose();
  }

  ThemeData _theme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final tokens = isDark ? BusTrackerTheme.dark : BusTrackerTheme.light;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: tokens.kmbAccent,
      brightness: brightness,
      primary: tokens.kmbAccent,
      onPrimary: tokens.onOperatorAccent,
      surface: tokens.cardSurface,
      onSurface: tokens.textPrimary,
      onSurfaceVariant: tokens.textSecondary,
      surfaceContainerLowest: tokens.cardSurface,
      surfaceContainerLow: tokens.canvas,
      surfaceContainer: tokens.subtleSurface,
      surfaceContainerHigh: tokens.subtleSurface,
      surfaceContainerHighest: tokens.stopCodeBg,
      outline: tokens.cardBorder,
      outlineVariant: tokens.cardBorder,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.canvas,
      dividerColor: tokens.cardBorder,
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.cardSurface,
        foregroundColor: tokens.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: tokens.cardBorder, width: 1)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.cardSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: tokens.kmbAccent.withValues(
          alpha: isDark ? 0.22 : 0.12,
        ),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? tokens.kmbAccent : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? tokens.kmbAccent : tokens.textSecondary,
          );
        }),
      ),
      cardTheme: CardThemeData(
        color: tokens.cardSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: tokens.cardBorder, width: 1),
        ),
      ),
      extensions: [tokens],
    );
  }

  @override
  Widget build(BuildContext context) {
    const locale = Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'HK',
    );
    return MaterialApp(
      title: 'Plan 0',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: const [locale],
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: TrackerShell(
        service: _service,
        homeStore: _homeStore,
        locationService: _locationService,
        liveActivityController: _liveActivityController,
      ),
    );
  }
}
