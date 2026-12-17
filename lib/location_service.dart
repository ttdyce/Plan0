import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

/// Reason why device location could not be obtained.
enum LocationFailureKind {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  unavailable,
}

/// Outcome of a [LocationService.getCurrentLocation] lookup.
sealed class LocationResult {
  const LocationResult();
}

/// Successful WGS84 coordinate fix.
class LocationSuccess extends LocationResult {
  const LocationSuccess({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
  });

  final double latitude;
  final double longitude;
  final double? accuracyMeters;
}

/// Location lookup failure classified by [kind].
class LocationFailure extends LocationResult {
  const LocationFailure(this.kind, [this.message]);

  final LocationFailureKind kind;
  final String? message;
}

/// Thin wrapper around `geolocator` for foreground when-in-use location lookups.
class LocationService {
  const LocationService();

  static const _timeout = Duration(seconds: 12);

  Future<LocationFailure?> ensureServiceAndPermission({
    bool requestPermission = true,
  }) async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        return const LocationFailure(LocationFailureKind.serviceDisabled);
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        if (requestPermission) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied) {
          return const LocationFailure(LocationFailureKind.permissionDenied);
        }
      }

      if (permission == LocationPermission.deniedForever ||
          permission == LocationPermission.unableToDetermine) {
        return const LocationFailure(
          LocationFailureKind.permissionDeniedForever,
        );
      }

      return null;
    } catch (error) {
      return classifyError(error);
    }
  }

  Future<LocationResult> getCurrentLocation({
    bool requestPermission = true,
  }) async {
    final failure = await ensureServiceAndPermission(
      requestPermission: requestPermission,
    );
    if (failure != null) {
      return failure;
    }

    try {
      final Position position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: _timeout,
          ),
        );
      } on TimeoutException {
        final fallback = await Geolocator.getLastKnownPosition();
        if (fallback != null) {
          return LocationSuccess(
            latitude: fallback.latitude,
            longitude: fallback.longitude,
            accuracyMeters: fallback.accuracy,
          );
        }
        return const LocationFailure(
          LocationFailureKind.unavailable,
          '定位逾時，請稍後重試。',
        );
      }

      return LocationSuccess(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
      );
    } catch (error) {
      return classifyError(error);
    }
  }

  Stream<Position> positionStream({int distanceFilterMeters = 12}) {
    return Geolocator.getPositionStream(
      locationSettings: LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilterMeters,
      ),
    );
  }

  LocationFailure classifyError(Object error) {
    return switch (error) {
      LocationServiceDisabledException() => const LocationFailure(
        LocationFailureKind.serviceDisabled,
      ),
      PermissionDeniedException() => const LocationFailure(
        LocationFailureKind.permissionDenied,
      ),
      TimeoutException() => const LocationFailure(
        LocationFailureKind.unavailable,
        '定位逾時，請稍後重試。',
      ),
      MissingPluginException() => const LocationFailure(
        LocationFailureKind.unavailable,
        '此裝置目前不支援定位功能。',
      ),
      PlatformException(:final message) => LocationFailure(
        LocationFailureKind.unavailable,
        message ?? '無法取得目前位置，請稍後重試。',
      ),
      _ => const LocationFailure(
        LocationFailureKind.unavailable,
        '無法取得目前位置，請稍後重試。',
      ),
    };
  }

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}
