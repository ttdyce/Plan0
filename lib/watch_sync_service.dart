import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';

/// Synchronizes pinned stop metadata to the paired Apple Watch app via the
/// `plan0/watch_sync` MethodChannel.
class WatchSyncService {
  WatchSyncService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'plan0/watch_sync';

  static bool get _isIosPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  final MethodChannel _channel;
  String? _lastSignature;

  /// Sends the resolved [pinnedStops] metadata to watchOS when the ordered list
  /// or its display labels change. No-ops on non-iOS platforms.
  Future<void> syncPinnedStops({
    required List<RouteStop> pinnedStops,
    required Catalog catalog,
  }) async {
    if (!_isIosPlatform) return;

    final serialized = <Map<String, Object?>>[];
    final signatureBuffer = StringBuffer();
    final seenKeys = <String>{};

    for (final stop in pinnedStops) {
      if (!seenKeys.add(stop.key)) continue;
      final route = catalog.routesByKey[stop.routeKey];
      final stopInfo = catalog.stopsById[stop.stopId];
      if (route == null || stopInfo == null) continue;

      final stopName = stopInfo.displayName;
      final stopCode = stopInfo.stopCode;
      if (signatureBuffer.isNotEmpty) {
        signatureBuffer.write('\n');
      }
      signatureBuffer
        ..write(stop.key)
        ..write('|')
        ..write(route.destination)
        ..write('|')
        ..write(stopName)
        ..write('|')
        ..write(stopCode ?? '');

      serialized.add(<String, Object?>{
        'key': stop.key,
        'routeNumber': stop.number,
        'directionCode': stop.direction.code,
        'serviceType': stop.serviceType,
        'sequence': stop.sequence,
        'stopId': stop.stopId,
        'destination': route.destination,
        'stopName': stopName,
        'stopCode': stopCode,
        'company': 'KMB',
        'etaTimestampsMs': const <int>[],
        'remark': '',
        'hasError': false,
        'updatedAtMs': null,
        'freshnessStage': 'pending',
        'isLoading': false,
      });
    }

    final signature = signatureBuffer.toString();
    if (_lastSignature == signature) return;
    _lastSignature = signature;

    try {
      await _channel.invokeMethod<bool>('syncPinnedStops', <String, Object?>{
        'stops': serialized,
      });
    } on MissingPluginException {
      // Ignore on unsupported hosts/tests.
    } on PlatformException {
      // Reset signature so the next change retries the transfer.
      _lastSignature = null;
    }
  }
}
