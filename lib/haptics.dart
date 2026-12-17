import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Semantic haptic feedback cues routed to CoreHaptics/Taptic Engine on iOS
/// with [HapticFeedback] fallback on other platforms.
abstract final class AppHaptics {
  static const _channel = MethodChannel('plan0/haptics');

  static bool get _useNativeIos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void prepare() {
    if (!_useNativeIos) return;
    unawaited(_invoke('prepare'));
  }

  static void keyTap() =>
      _play('keyTap', fallback: HapticFeedback.selectionClick);

  static void keyDone() =>
      _play('keyDone', fallback: HapticFeedback.lightImpact);

  static void tabSwitch() =>
      _play('tabSwitch', fallback: HapticFeedback.selectionClick);

  static void editToggle() =>
      _play('editToggle', fallback: HapticFeedback.selectionClick);

  static void clearSearch() =>
      _play('clearSearch', fallback: HapticFeedback.selectionClick);

  static void pin() => _play('pin', fallback: HapticFeedback.lightImpact);

  static void unpin() =>
      _play('unpin', fallback: HapticFeedback.selectionClick);

  static void confirmDone() =>
      _play('confirmDone', fallback: HapticFeedback.lightImpact);

  static void dragPickup() =>
      _play('dragPickup', fallback: HapticFeedback.mediumImpact);

  static void dragDrop() =>
      _play('dragDrop', fallback: HapticFeedback.selectionClick);

  static void swipeThreshold() =>
      _play('swipeThreshold', fallback: HapticFeedback.lightImpact);

  static void remove() =>
      _play('remove', fallback: HapticFeedback.mediumImpact);

  static void clearAll() =>
      _play('clearAll', fallback: HapticFeedback.heavyImpact);

  static void undo() => _play('undo', fallback: HapticFeedback.lightImpact);

  static void refresh() =>
      _play('refresh', fallback: HapticFeedback.lightImpact);

  static void heartbeat() => _play('heartbeat', fallback: _heartbeatFallback);

  static Future<void> _heartbeatFallback() async {
    await HapticFeedback.heavyImpact();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await HapticFeedback.mediumImpact();
  }

  static void _play(String cue, {required Future<void> Function() fallback}) {
    if (_useNativeIos) {
      unawaited(_playIosWithFallback(cue, fallback));
      return;
    }
    unawaited(fallback());
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Ignore platform channel errors on unsupported environments.
    } on MissingPluginException {
      // Ignore when running in unit tests without native host.
    }
  }

  static Future<void> _playIosWithFallback(
    String cue,
    Future<void> Function() fallback,
  ) async {
    try {
      await _channel.invokeMethod<void>('play', cue);
    } on PlatformException {
      await fallback();
    } on MissingPluginException {
      await fallback();
    }
  }
}
