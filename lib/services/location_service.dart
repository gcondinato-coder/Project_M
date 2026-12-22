import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import 'device_access_requests.dart';

/// One foreground GPS session shared by Home and Navigation.
class LocationService extends ChangeNotifier {
  LocationService({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final shared = LocationService();
  static const _settingsChannel = MethodChannel('projectm/location_settings');
  static const _maximumCachedPositionAge = Duration(minutes: 1);
  static const _maximumClockSkew = Duration(seconds: 5);

  final DateTime Function() _now;

  Position? position;
  String status = 'Checking GPS access...';
  bool isLoading = true;

  StreamSubscription<Position>? _positions;
  StreamSubscription<ServiceStatus>? _serviceStatus;
  Future<void>? _attempt;
  Future<void>? _positionCancellation;
  bool _automatic = false;
  bool _foreground = false;
  bool _requiresUserAction = false;
  bool _retryAfterAttempt = false;
  bool _disposed = false;
  int _generation = 0;
  int _streamGeneration = 0;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> startAutomaticTracking() {
    if (_disposed) return Future<void>.value();
    if (!_automatic) _requiresUserAction = false;
    _automatic = true;
    _foreground = true;
    return _ensureTracking();
  }

  void pauseAutomaticTracking() {
    _foreground = false;
    _clearPositionStream();
    _update('GPS paused.', loading: false);
  }

  Future<void> resumeAutomaticTracking({bool retryRequests = true}) {
    if (_disposed || !_automatic) return Future<void>.value();
    _foreground = true;
    if (retryRequests && _attempt == null) _requiresUserAction = false;
    return _ensureTracking();
  }

  Future<void> refresh() {
    _requiresUserAction = false;
    _clearPositionStream();
    return startAutomaticTracking();
  }

  Future<void> _ensureTracking() {
    if (_disposed || !_automatic || !_foreground || _requiresUserAction) {
      return Future<void>.value();
    }
    if (_attempt != null) {
      _retryAfterAttempt = true;
      return _attempt!;
    }
    if (_positions != null) return Future<void>.value();
    _retryAfterAttempt = false;
    return _attempt = _startTracking().whenComplete(() {
      _attempt = null;
      if (_retryAfterAttempt) {
        _retryAfterAttempt = false;
        unawaited(_ensureTracking());
      }
    });
  }

  bool _canTrack(int generation) =>
      !_disposed && _automatic && _foreground && generation == _generation;

  Future<void> _startTracking() async {
    final generation = _generation;
    _update('Checking GPS access...', loading: true);
    try {
      _watchServiceStatus();
      var enabled = await Geolocator.isLocationServiceEnabled();
      if (!_canTrack(generation)) return;
      if (!enabled && !_isAndroid) {
        _requiresUserAction = true;
        _update('Location services are disabled.', loading: false);
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (!_canTrack(generation)) return;
      if (permission == LocationPermission.denied) {
        permission = await DeviceAccessRequests.run(() async {
          if (!_canTrack(generation)) return LocationPermission.denied;
          return Geolocator.requestPermission();
        });
      }
      if (_disposed || generation != _generation) return;
      if (permission == LocationPermission.deniedForever) {
        _requiresUserAction = true;
        _update('Allow location permission in app settings.', loading: false);
        return;
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        _requiresUserAction = true;
        _update('Location permission denied.', loading: false);
        return;
      }
      if (!_canTrack(generation)) return;

      if (!enabled) {
        _update('Allow Location to turn on for automatic GPS.', loading: true);
        enabled = await DeviceAccessRequests.run(() async {
          if (!_canTrack(generation)) return false;
          return await _settingsChannel.invokeMethod<bool>(
                'requestEnableLocation',
              ) ??
              false;
        });
        if (_disposed || generation != _generation) return;
        if (!enabled) {
          _requiresUserAction = true;
          _update(
            'Location is off. Allow Location when you reopen the app.',
            loading: false,
          );
          return;
        }
      }
      if (!_canTrack(generation)) return;

      await _waitForPositionCancellation();
      if (!_canTrack(generation)) return;
      final streamGeneration = ++_streamGeneration;
      _update('Waiting for satellite lock...', loading: true);
      unawaited(_showLastKnownPosition(generation, streamGeneration));
      _positions =
          Geolocator.getPositionStream(
            locationSettings: _isAndroid
                ? AndroidSettings(
                    // Settings were resolved above; do not open a second dialog.
                    forceLocationManager: true,
                    accuracy: LocationAccuracy.high,
                    distanceFilter: 3,
                  )
                : const LocationSettings(
                    accuracy: LocationAccuracy.high,
                    distanceFilter: 3,
                  ),
          ).listen(
            (value) {
              if (!_canTrack(generation) ||
                  streamGeneration != _streamGeneration) {
                return;
              }
              position = value;
              _update('GPS signal acquired', loading: false);
            },
            onError: (Object error) {
              if (!_canTrack(generation) ||
                  streamGeneration != _streamGeneration) {
                return;
              }
              _requiresUserAction = error is! LocationServiceDisabledException;
              _clearPositionStream();
              _update(
                'Unable to read current location. Use Refresh GPS to retry.',
                loading: false,
              );
              if (!_requiresUserAction) unawaited(_ensureTracking());
            },
            cancelOnError: true,
          );
    } on Object {
      if (!_canTrack(generation)) return;
      _requiresUserAction = true;
      _update(
        'Unable to start location tracking. Use Refresh GPS to retry.',
        loading: false,
      );
    }
  }

  void _watchServiceStatus() {
    try {
      _serviceStatus ??= Geolocator.getServiceStatusStream().listen(
        (serviceStatus) {
          if (_disposed || !_automatic) return;
          if (serviceStatus == ServiceStatus.disabled) {
            _clearPositionStream();
            _update('Location services are disabled.', loading: false);
          } else {
            _requiresUserAction = false;
          }
          if (_foreground) unawaited(_ensureTracking());
        },
        onError: (Object _) {
          // Permission and service checks still work without status events.
        },
      );
    } on Object {
      // Some platforms do not provide location-service status events.
    }
  }

  Future<void> _showLastKnownPosition(
    int generation,
    int streamGeneration,
  ) async {
    try {
      final recent = await Geolocator.getLastKnownPosition(
        forceAndroidLocationManager: _isAndroid,
      );
      if (!_canTrack(generation) ||
          streamGeneration != _streamGeneration ||
          recent == null ||
          position != null) {
        return;
      }
      final age = _now().difference(recent.timestamp);
      if (age > _maximumCachedPositionAge || age < -_maximumClockSkew) {
        // Old cached coordinates must not unlock a nearby area's soil test.
        // Keep waiting for the live stream when this fix is no longer current.
        return;
      }
      position = recent;
      _update('Using recent location - improving accuracy...', loading: false);
    } on Object {
      // Live GPS can still supply a position when no cached fix is available.
    }
  }

  void _clearPositionStream() {
    _streamGeneration++;
    final cancellation = _positions?.cancel();
    _positions = null;
    position = null;
    if (cancellation != null) {
      _positionCancellation = cancellation.catchError((Object _) {});
    }
  }

  void _update(String value, {required bool loading}) {
    if (_disposed) return;
    status = value;
    isLoading = loading;
    notifyListeners();
  }

  Future<void> _waitForPositionCancellation() async {
    final cancellation = _positionCancellation;
    if (cancellation == null) return;
    await cancellation;
    if (identical(_positionCancellation, cancellation)) {
      _positionCancellation = null;
    }
  }

  Future<void> stopAutomaticTracking() async {
    _automatic = false;
    _foreground = false;
    _generation++;
    _retryAfterAttempt = false;
    _clearPositionStream();
    await _serviceStatus?.cancel();
    _serviceStatus = null;
    await _waitForPositionCancellation();
    _update('Location tracking stopped.', loading: false);
  }

  @override
  void dispose() {
    unawaited(stopAutomaticTracking());
    _disposed = true;
    super.dispose();
  }
}
