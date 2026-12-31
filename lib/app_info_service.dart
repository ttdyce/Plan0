import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';

/// Platform application metadata exposed via the `plan0/app_info` channel.
@immutable
class AppInfo {
  const AppInfo({
    this.version = '',
    this.buildNumber = '',
    this.hasGoogleMapsLicense = false,
  });

  final String version;
  final String buildNumber;
  final bool hasGoogleMapsLicense;

  /// Human-readable version label, e.g. `1.0.0 (1)`, or empty when unavailable.
  String get versionLabel {
    if (version.isEmpty && buildNumber.isEmpty) return '';
    if (buildNumber.isEmpty) return version;
    if (version.isEmpty) return buildNumber;
    return '$version ($buildNumber)';
  }
}

/// Retrieves app version info and Google Maps SDK legal notices from native code.
class AppInfoService {
  const AppInfoService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'plan0/app_info';

  final MethodChannel _channel;

  Future<AppInfo> getAppInfo() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('getAppInfo');
      if (raw == null) return const AppInfo();
      final version = raw['version'];
      final buildNumber = raw['buildNumber'];
      final hasLicense = raw['hasGoogleMapsLicense'];
      return AppInfo(
        version: version is String ? version : '',
        buildNumber: buildNumber is String ? buildNumber : '',
        hasGoogleMapsLicense: hasLicense == true,
      );
    } on MissingPluginException {
      return const AppInfo();
    } on PlatformException {
      return const AppInfo();
    }
  }

  Future<String?> getGoogleMapsLicense() async {
    try {
      final text = await _channel.invokeMethod<String>('getGoogleMapsLicense');
      if (text == null || text.trim().isEmpty) return null;
      return text;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
