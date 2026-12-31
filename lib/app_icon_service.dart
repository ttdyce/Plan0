import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';

/// User-selectable Plan 0 app icon color variants matching native iOS alternate
/// icons and Android launcher activity aliases.
enum AppIconOption {
  crimson(
    id: 'default',
    label: '九巴紅',
    isDefault: true,
    lightAsset: 'assets/app_icons/p1_light.png',
    darkAsset: 'assets/app_icons/p1_dark.png',
  ),
  mono(
    id: 'mono',
    label: '炭黑',
    isDefault: false,
    lightAsset: 'assets/app_icons/p2_light.png',
    darkAsset: 'assets/app_icons/p2_dark.png',
  ),
  blue(
    id: 'blue',
    label: '藍色',
    isDefault: false,
    lightAsset: 'assets/app_icons/p3_light.png',
    darkAsset: 'assets/app_icons/p3_dark.png',
  ),
  orange(
    id: 'orange',
    label: '橙色',
    isDefault: false,
    lightAsset: 'assets/app_icons/p4_light.png',
    darkAsset: 'assets/app_icons/p4_dark.png',
  ),
  green(
    id: 'green',
    label: '綠色',
    isDefault: false,
    lightAsset: 'assets/app_icons/p5_light.png',
    darkAsset: 'assets/app_icons/p5_dark.png',
  ),
  purple(
    id: 'purple',
    label: '紫色',
    isDefault: false,
    lightAsset: 'assets/app_icons/p6_light.png',
    darkAsset: 'assets/app_icons/p6_dark.png',
  );

  const AppIconOption({
    required this.id,
    required this.label,
    required this.isDefault,
    required this.lightAsset,
    required this.darkAsset,
  });

  final String id;
  final String label;
  final bool isDefault;
  final String lightAsset;
  final String darkAsset;

  static AppIconOption? _tryFromId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final option in values) {
      if (option.id == id) {
        return option;
      }
    }
    return null;
  }

  /// Resolves a base icon color id back to an [AppIconOption], defaulting to
  /// [AppIconOption.crimson] when null or unrecognized.
  static AppIconOption fromId(String? id) {
    return _tryFromId(id) ?? AppIconOption.crimson;
  }
}

/// Appearance mode for the home-screen app icon: fixed Dark (default), fixed
/// Light, or System-Adaptive (Light/Dark).
enum AppIconAppearance {
  dark(label: '深色', keySuffix: ''),
  light(label: '淺色', keySuffix: '_light'),
  system(label: '跟隨系統', keySuffix: '_system');

  const AppIconAppearance({required this.label, required this.keySuffix});

  final String label;
  final String keySuffix;
}

/// Complete app icon selection pairing a color [option] with its [appearance].
@immutable
class AppIconSelection {
  const AppIconSelection({
    required this.option,
    this.appearance = AppIconAppearance.dark,
  });

  static const defaultSelection = AppIconSelection(
    option: AppIconOption.crimson,
    appearance: AppIconAppearance.dark,
  );

  final AppIconOption option;
  final AppIconAppearance appearance;

  /// Canonical platform key sent over the `plan0/app_icon` channel.
  String get key => '${option.id}${appearance.keySuffix}';

  /// Resolves a canonical platform icon key back to an [AppIconSelection],
  /// falling back to [defaultSelection] if null or unrecognized.
  static AppIconSelection fromKey(String? key) {
    if (key == null || key.isEmpty) {
      return defaultSelection;
    }
    for (final appearance in const [
      AppIconAppearance.light,
      AppIconAppearance.system,
    ]) {
      if (key.endsWith(appearance.keySuffix)) {
        final baseId = key.substring(
          0,
          key.length - appearance.keySuffix.length,
        );
        final option = AppIconOption._tryFromId(baseId);
        if (option == null) {
          return defaultSelection;
        }
        return AppIconSelection(option: option, appearance: appearance);
      }
    }
    final option = AppIconOption._tryFromId(key);
    if (option == null) {
      return defaultSelection;
    }
    return AppIconSelection(option: option, appearance: AppIconAppearance.dark);
  }

  AppIconSelection copyWith({
    AppIconOption? option,
    AppIconAppearance? appearance,
  }) {
    return AppIconSelection(
      option: option ?? this.option,
      appearance: appearance ?? this.appearance,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppIconSelection &&
            other.option == option &&
            other.appearance == appearance;
  }

  @override
  int get hashCode => Object.hash(option, appearance);
}

/// Bridges Flutter to native iOS/Android app icon switching over the
/// `plan0/app_icon` [MethodChannel].
class AppIconService {
  const AppIconService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'plan0/app_icon';

  final MethodChannel _channel;

  /// Returns the currently active [AppIconSelection], falling back to
  /// [AppIconSelection.defaultSelection] on unsupported platforms or errors.
  Future<AppIconSelection> getCurrentIcon() async {
    try {
      final key = await _channel.invokeMethod<String>('getIcon');
      return AppIconSelection.fromKey(key);
    } on MissingPluginException {
      return AppIconSelection.defaultSelection;
    } on PlatformException {
      return AppIconSelection.defaultSelection;
    }
  }

  /// Switches the native launcher/home screen app icon to [selection].
  Future<void> setIcon(AppIconSelection selection) async {
    await _channel.invokeMethod<void>('setIcon', selection.key);
  }
}
