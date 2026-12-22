import 'dart:async';

/// Serializes Android permission and device-enable dialogs.
class DeviceAccessRequests {
  static Future<void>? _pending;
  static bool get isPending => _pending != null;

  static Future<T> run<T>(Future<T> Function() request) async {
    while (_pending != null) {
      await _pending;
    }
    final finished = Completer<void>();
    _pending = finished.future;
    try {
      return await request();
    } finally {
      _pending = null;
      finished.complete();
    }
  }
}
