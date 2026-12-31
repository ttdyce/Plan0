import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../app_icon_service.dart';
import '../app_info_service.dart';
import '../haptics.dart';
import '../theme.dart';

/// App settings screen featuring the home-screen app icon picker and legal info.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.service = const AppIconService(),
    this.appInfoService = const AppInfoService(),
  });

  final AppIconService service;
  final AppInfoService appInfoService;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppIconSelection _selected = AppIconSelection.defaultSelection;
  AppInfo _appInfo = const AppInfo();
  bool _loading = true;
  bool _switching = false;
  AppIconOption? _switchingOption;
  AppIconAppearance? _switchingAppearance;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCurrentIcon());
    unawaited(_loadAppInfo());
  }

  Future<void> _loadAppInfo() async {
    final info = await widget.appInfoService.getAppInfo();
    if (!mounted) return;
    setState(() => _appInfo = info);
  }

  Future<void> _loadCurrentIcon() async {
    final current = await widget.service.getCurrentIcon();
    if (!mounted) return;
    setState(() {
      if (!_switching) {
        _selected = current;
      }
      _loading = false;
    });
  }

  void _showSnackBar(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _applySelection(
    AppIconSelection next, {
    required bool changedAppearance,
  }) async {
    if (_loading || _switching || next == _selected) return;
    AppHaptics.keyTap();
    setState(() {
      _switching = true;
      _switchingOption = changedAppearance ? null : next.option;
      _switchingAppearance = changedAppearance ? next.appearance : null;
    });

    try {
      await widget.service.setIcon(next);
      if (!mounted) return;
      setState(() {
        _selected = next;
        _switching = false;
        _switchingOption = null;
        _switchingAppearance = null;
      });
      AppHaptics.confirmDone();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final message = changedAppearance
            ? '已切換為「${next.appearance.label}」圖示外觀，主畫面可能需要數秒更新'
            : '已更換為「${next.option.label}」圖示，主畫面可能需要數秒更新';
        _showSnackBar(message);
      }
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _switching = false;
        _switchingOption = null;
        _switchingAppearance = null;
      });
      _showSnackBar('未能更換應用程式圖示，請稍後再試');
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _switching = false;
        _switchingOption = null;
        _switchingAppearance = null;
      });
      _showSnackBar('未能更換應用程式圖示，請稍後再試');
    }
  }

  Widget _buildIconTile(
    BuildContext context,
    AppIconOption option, {
    required bool showDarkPreview,
    required BusTrackerTheme tokens,
  }) {
    final theme = Theme.of(context);
    final selected = !_loading && option == _selected.option;
    final busy =
        _switching &&
        _switchingAppearance == null &&
        _switchingOption == option;
    final assetPath = showDarkPreview ? option.darkAsset : option.lightAsset;

    return Semantics(
      button: true,
      selected: selected,
      label: option.isDefault ? '${option.label}（預設）' : option.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: (_loading || _switching)
              ? null
              : () => unawaited(
                  _applySelection(
                    _selected.copyWith(option: option),
                    changedAppearance: false,
                  ),
                ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 84),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(
                          color: selected
                              ? tokens.kmbAccent
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: Container(
                              foregroundDecoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(17),
                                border: Border.all(
                                  color: tokens.cardBorder,
                                  width: 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(17),
                                child: Image.asset(
                                  assetPath,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  filterQuality: FilterQuality.medium,
                                ),
                              ),
                            ),
                          ),
                          if (busy)
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: tokens.cardSurface.withValues(
                                    alpha: 0.55,
                                  ),
                                  borderRadius: BorderRadius.circular(17),
                                ),
                                child: Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: tokens.kmbAccent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (selected && !busy)
                            Positioned(
                              right: -4,
                              bottom: -4,
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: tokens.kmbAccent,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: tokens.cardSurface,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  Icons.check,
                                  size: 13,
                                  color: tokens.onOperatorAccent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? tokens.kmbAccent : tokens.textPrimary,
                  ),
                ),
                if (option.isDefault) ...[
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.subtleSurface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: tokens.cardBorder, width: 1),
                    ),
                    child: Text(
                      '預設',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIconGrid(
    BuildContext context, {
    required bool showDarkPreview,
    required BusTrackerTheme tokens,
  }) {
    const columns = 3;
    const options = AppIconOption.values;
    final rows = <Widget>[];
    for (var start = 0; start < options.length; start += columns) {
      if (rows.isNotEmpty) {
        rows.add(const SizedBox(height: 8));
      }
      final rowChildren = <Widget>[];
      for (var col = 0; col < columns; col++) {
        if (col > 0) {
          rowChildren.add(const SizedBox(width: 8));
        }
        final index = start + col;
        if (index < options.length) {
          rowChildren.add(
            Expanded(
              child: _buildIconTile(
                context,
                options[index],
                showDarkPreview: showDarkPreview,
                tokens: tokens,
              ),
            ),
          );
        } else {
          rowChildren.add(const Expanded(child: SizedBox.shrink()));
        }
      }
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rowChildren,
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final showDarkPreview = switch (_selected.appearance) {
      AppIconAppearance.dark => true,
      AppIconAppearance.light => false,
      AppIconAppearance.system => isDark,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '應用程式圖示',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            if (_switchingAppearance != null)
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: tokens.kmbAccent,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '選擇主畫面顯示的 Plan 0 圖示',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<AppIconAppearance>(
                            showSelectedIcon: false,
                            segments: [
                              for (final appearance in AppIconAppearance.values)
                                ButtonSegment<AppIconAppearance>(
                                  value: appearance,
                                  label: Text(appearance.label),
                                  enabled: !_loading && !_switching,
                                ),
                            ],
                            selected: <AppIconAppearance>{_selected.appearance},
                            onSelectionChanged: (_loading || _switching)
                                ? null
                                : (selection) {
                                    if (selection.isEmpty) return;
                                    final nextAppearance = selection.first;
                                    unawaited(
                                      _applySelection(
                                        _selected.copyWith(
                                          appearance: nextAppearance,
                                        ),
                                        changedAppearance: true,
                                      ),
                                    );
                                  },
                            style: SegmentedButton.styleFrom(
                              backgroundColor: tokens.subtleSurface,
                              foregroundColor: tokens.textSecondary,
                              selectedBackgroundColor: tokens.kmbAccent
                                  .withValues(alpha: isDark ? 0.24 : 0.12),
                              selectedForegroundColor: tokens.kmbAccent,
                              side: BorderSide(
                                color: tokens.cardBorder,
                                width: 1,
                              ),
                              textStyle: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        _buildIconGrid(
                          context,
                          showDarkPreview: showDarkPreview,
                          tokens: tokens,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                  child: Text(
                    '預設使用深色圖示，亦可固定使用淺色或跟隨系統外觀。選擇「跟隨系統」後，iOS 18 及支援夜間圖示的 Android 啟動器會自動切換淺色／深色；iOS 亦支援主畫面著色模式。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                _buildAboutSection(context, tokens),
                if (_appInfo.versionLabel.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
                    child: Text(
                      'Plan 0 · 版本 ${_appInfo.versionLabel}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAboutSection(BuildContext context, BusTrackerTheme tokens) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '關於與法律資訊',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '資料來源',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '本應用程式的路線、巴士站及實時到站時間資料來自 DATA.GOV.HK（資料一線通）、九龍巴士（一九三三）有限公司（KMB）及龍運巴士有限公司（LWB）。資料版權歸香港特別行政區政府及相關巴士公司所有，到站時間僅供參考。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.cardBorder),
          ListTile(
            leading: Icon(Icons.privacy_tip_outlined, color: tokens.textSecondary),
            title: const Text('私隱聲明'),
            trailing: Icon(Icons.chevron_right, color: tokens.textSecondary),
            onTap: () => unawaited(_showPrivacySheet(context)),
          ),
          if (_appInfo.hasGoogleMapsLicense) ...[
            Divider(height: 1, color: tokens.cardBorder),
            ListTile(
              leading: Icon(Icons.map_outlined, color: tokens.textSecondary),
              title: const Text('Google Maps 法律聲明'),
              trailing: Icon(Icons.chevron_right, color: tokens.textSecondary),
              onTap: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (context) => _GoogleMapsLicenseScreen(
                      appInfoService: widget.appInfoService,
                    ),
                  ),
                ),
              ),
            ),
          ],
          Divider(height: 1, color: tokens.cardBorder),
          ListTile(
            leading: Icon(Icons.description_outlined, color: tokens.textSecondary),
            title: const Text('開放原始碼授權'),
            trailing: Icon(Icons.chevron_right, color: tokens.textSecondary),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Plan 0',
              applicationVersion: _appInfo.versionLabel.isEmpty
                  ? null
                  : _appInfo.versionLabel,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showPrivacySheet(BuildContext context) {
    final tokens = BusTrackerTheme.of(context);
    final theme = Theme.of(context);
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('私隱聲明'),
        content: SingleChildScrollView(
          child: Text(
            'Plan 0 無須建立帳戶，亦不會進行跨應用程式追蹤或向第三方出售個人資料。\n\n'
            '• 位置資料：僅在您使用「附近」或路線地圖定位功能時於前景讀取，用於尋找附近巴士站及在地圖顯示位置，不會儲存或上傳至開發者伺服器。\n\n'
            '• 本機儲存：常用站點、置頂路線與每日路線快取僅儲存在您的裝置上。\n\n'
            '• iOS 即時動態：啟用即時動態時，系統推播權杖與所追蹤的巴士站識別碼會暫時傳送至推播轉送服務以提供背景更新，並於即時動態結束後移除。\n\n'
            '• 第三方服務：路線地圖採用 Google Maps SDK，巴士資料直接向 DATA.GOV.HK 公開 API 讀取，均受其各自私隱條款約束。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.textPrimary,
              height: 1.5,
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('關閉'),
          ),
        ],
      ),
    );
  }
}

class _GoogleMapsLicenseScreen extends StatefulWidget {
  const _GoogleMapsLicenseScreen({required this.appInfoService});

  final AppInfoService appInfoService;

  @override
  State<_GoogleMapsLicenseScreen> createState() =>
      _GoogleMapsLicenseScreenState();
}

class _GoogleMapsLicenseScreenState extends State<_GoogleMapsLicenseScreen> {
  late final Future<String?> _licenseFuture;

  @override
  void initState() {
    super.initState();
    _licenseFuture = widget.appInfoService.getGoogleMapsLicense();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = BusTrackerTheme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Google Maps 法律聲明')),
      body: SafeArea(
        child: FutureBuilder<String?>(
          future: _licenseFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final text = snapshot.data;
            if (text == null || text.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '未能載入 Google Maps 法律聲明。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              );
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                  height: 1.45,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
