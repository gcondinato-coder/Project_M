import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

import '../models/hardware_monitor.dart';
import 'device_access_requests.dart';

/// Bluetooth Classic (SPP) connection for the ESP32 `BluetoothSerial` sketch.
///
/// The filename is retained so existing screens can keep their import, but
/// this service intentionally uses Bluetooth Classic rather than BLE.
class SoilBleService {
  static final shared = SoilBleService();

  final FlutterClassicBluetooth _bluetooth = FlutterClassicBluetooth();
  final bluetoothEnabled = ValueNotifier<bool>(false);
  final status = ValueNotifier<String>('Connecting to ESP32_SoilSensor…');
  final connected = ValueNotifier<bool>(false);
  final hardware = ValueNotifier<HardwareMonitorSnapshot>(
    const HardwareMonitorSnapshot.disconnected(),
  );
  static const hardwareStaleAfter = Duration(seconds: 15);
  final _readings = StreamController<SoilReadings>.broadcast();
  final _progress = StreamController<SoilTestProgress>.broadcast();
  final _testFinished = StreamController<bool>.broadcast();

  BtcConnection? _connection;
  BtcDevice? _lastDevice;
  StreamSubscription<BtcAdapterState>? _adapterSubscription;
  StreamSubscription<Uint8List>? _inputSubscription;
  StreamSubscription<BtcConnectionState>? _stateSubscription;
  Future<void>? _connectionAttempt;
  Timer? _retryTimer;
  Timer? _hardwareExpiry;
  VoidCallback? _cancelDiscovery;
  bool _automatic = false;
  bool _foreground = false;
  bool _enablePrompted = false;
  bool _requiresUserAction = false;
  bool _systemRequestPending = false;
  bool _skipPermissionResetOnResume = false;
  bool _nativeConnectionPending = false;
  bool _disposed = false;
  int _generation = 0;
  String _incoming = '';
  bool _readingResult = false;
  final Map<String, double> _resultValues = {};

  bool get isConnected => _connection?.isConnected ?? false;
  bool isTestRunning = false;
  SoilReadings? lastReading;
  SoilTestProgress? lastProgress;
  Stream<SoilReadings> get readings => _readings.stream;
  Stream<SoilTestProgress> get progress => _progress.stream;
  Stream<bool> get testFinished => _testFinished.stream;

  /// Keeps one app-wide connection, including when the test screen closes.
  Future<void> startAutomaticConnection() {
    if (_disposed) return Future<void>.value();
    if (!_automatic) {
      _enablePrompted = false;
      _requiresUserAction = false;
    }
    _automatic = true;
    _foreground = true;
    return _ensureAutomaticConnection();
  }

  void pauseAutomaticConnection() {
    if (_systemRequestPending) _skipPermissionResetOnResume = true;
    _foreground = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _cancelDiscovery?.call();
  }

  Future<void> resumeAutomaticConnection({bool retryRequests = true}) {
    if (_disposed || !_automatic) return Future<void>.value();
    _foreground = true;
    // A permission or enable dialog can itself pause/resume the activity.
    // Do not repeat a declined dialog while its original attempt is pending.
    if (retryRequests &&
        _connectionAttempt == null &&
        !_skipPermissionResetOnResume) {
      _enablePrompted = false;
      _requiresUserAction = false;
    }
    _skipPermissionResetOnResume = false;
    return _ensureAutomaticConnection();
  }

  Future<void> _ensureAutomaticConnection() {
    if (_disposed ||
        !_automatic ||
        !_foreground ||
        _requiresUserAction ||
        isConnected ||
        _nativeConnectionPending) {
      return Future<void>.value();
    }
    return _connectionAttempt ??= _connectAutomatically().whenComplete(() {
      _connectionAttempt = null;
      _scheduleRetry();
    });
  }

  bool _canConnect(int generation) =>
      !_disposed && _automatic && _foreground && generation == _generation;

  Future<void> _connectAutomatically() async {
    final generation = _generation;
    _retryTimer?.cancel();
    _retryTimer = null;
    try {
      if (!await _bluetooth.isSupported()) {
        _requiresUserAction = true;
        _setStatus(
          'This phone does not support Bluetooth Classic soil testing.',
        );
        return;
      }
      if (!_canConnect(generation)) return;
      _adapterSubscription ??= _bluetooth.adapterState.listen(
        _handleAdapterState,
        onError: (Object error) {
          _setStatus(
            'Bluetooth status is unavailable. Reopen the app to retry.',
          );
        },
      );
      final enabled = await _bluetooth.isEnabled();
      bluetoothEnabled.value = enabled;
      if (!enabled) {
        if (!_canConnect(generation)) return;
        if (_enablePrompted) {
          _requiresUserAction = true;
          _setStatus('Allow Bluetooth to turn on for automatic connection.');
          return;
        }
        _enablePrompted = true;
        _setStatus('Allow Bluetooth to turn on for automatic connection.');
        final enabled = await _withSystemRequest(_bluetooth.enableBluetooth);
        if (!enabled || !await _bluetooth.isEnabled()) {
          if (_disposed || generation != _generation) return;
          _requiresUserAction = true;
          _setStatus(
            'Bluetooth is off. Allow Bluetooth when you reopen the app.',
          );
          return;
        }
        bluetoothEnabled.value = true;
      }
      if (!_canConnect(generation)) return;
      _setStatus('Looking for ESP32_SoilSensor…');
      // Paired devices connect immediately, without waiting for discovery.
      final paired = await _withSystemRequest(_bluetooth.getPairedDevices);
      if (!_canConnect(generation)) return;
      var device = _findSensor(paired);
      if (device == null) {
        final nearby = await _discoverSensors();
        if (!_canConnect(generation)) return;
        device = _findSensor(nearby);
      }
      if (device == null) {
        _setStatus(
          'ESP32_SoilSensor not found. Keep it powered on and nearby; reconnecting automatically…',
        );
        return;
      }
      _setStatus('Connecting to ESP32_SoilSensor…');
      await _connectToDevice(device, generation);
    } on BtcPermissionException {
      if (_disposed || generation != _generation) return;
      _requiresUserAction = true;
      _setStatus('Allow Nearby devices permission for automatic connection.');
    } on BtcUnsupportedException {
      if (_disposed || generation != _generation) return;
      _requiresUserAction = true;
      _setStatus('Bluetooth soil testing is unavailable on this device.');
    } on MissingPluginException {
      if (_disposed || generation != _generation) return;
      _requiresUserAction = true;
      _setStatus('Bluetooth soil testing is unavailable on this device.');
    } on Object {
      if (_canConnect(generation)) {
        _setStatus(
          'Could not connect to ESP32_SoilSensor. Retrying automatically…',
        );
      }
    }
  }

  Future<T> _withSystemRequest<T>(Future<T> Function() request) async {
    _systemRequestPending = true;
    try {
      return await DeviceAccessRequests.run(() {
        if (!_foreground || !_automatic || _disposed) {
          throw StateError(
            'Device access paused while the app is backgrounded.',
          );
        }
        return request();
      });
    } finally {
      _systemRequestPending = false;
    }
  }

  BtcDevice? _findSensor(List<BtcDevice> devices) {
    final sensors = devices
        .where(
          (device) =>
              device.name?.trim().toLowerCase() == 'esp32_soilsensor' ||
              device.alias?.trim().toLowerCase() == 'esp32_soilsensor',
        )
        .toList();
    for (final device in sensors) {
      if (device.address == _lastDevice?.address) return device;
    }
    return sensors.isEmpty ? null : sensors.first;
  }

  Future<List<BtcDevice>> _discoverSensors() async {
    final devices = <String, BtcDevice>{};
    final finished = Completer<void>();
    Timer? timeout;
    bool started = false;
    Object? discoveryError;
    void finish() {
      if (!finished.isCompleted) finished.complete();
    }

    _cancelDiscovery = finish;
    final subscription = _bluetooth.discoveryResults.listen(
      (device) {
        devices[device.address] =
            devices[device.address]?.mergedWith(device) ?? device;
        if (_findSensor(devices.values.toList()) != null) finish();
      },
      onError: (Object error) {
        discoveryError = error;
        finish();
      },
    );
    try {
      await _withSystemRequest(_bluetooth.startDiscovery);
      started = true;
      if (!finished.isCompleted) {
        timeout = Timer(const Duration(seconds: 8), finish);
      }
      await finished.future;
      final error = discoveryError;
      if (error != null) throw error;
      return devices.values.toList();
    } finally {
      _cancelDiscovery = null;
      timeout?.cancel();
      // Avoid another permission request if starting discovery was denied.
      if (started) {
        try {
          await _bluetooth.stopDiscovery();
        } on Object {
          // The adapter may have been turned off during discovery.
        }
      }
      await subscription.cancel();
    }
  }

  void _handleAdapterState(BtcAdapterState state) {
    bluetoothEnabled.value = state == BtcAdapterState.on;
    if (_disposed || !_automatic) return;
    if (state == BtcAdapterState.on) {
      _enablePrompted = false;
      _requiresUserAction = false;
      unawaited(_ensureAutomaticConnection());
    } else if (state == BtcAdapterState.off) {
      final connection = _connection;
      if (connection != null) _handleLinkLoss(connection);
      unawaited(_ensureAutomaticConnection());
    }
  }

  void _scheduleRetry() {
    if (_disposed ||
        !_automatic ||
        !_foreground ||
        _requiresUserAction ||
        isConnected ||
        _nativeConnectionPending ||
        _retryTimer != null) {
      return;
    }
    _retryTimer = Timer(const Duration(seconds: 5), () {
      _retryTimer = null;
      unawaited(_ensureAutomaticConnection());
    });
  }

  Future<void> _connectToDevice(BtcDevice device, int generation) async {
    await disconnect();
    if (!_canConnect(generation)) return;

    // Keep the original future so a native connection completing after our
    // timeout or app shutdown can be closed instead of becoming an orphan.
    _nativeConnectionPending = true;
    final pending =
        _withSystemRequest(
          () => _bluetooth.connect(address: device.address),
        ).then(
          (connection) {
            _nativeConnectionPending = false;
            return connection;
          },
          onError: (Object error, StackTrace stack) {
            _nativeConnectionPending = false;
            Error.throwWithStackTrace(error, stack);
          },
        );
    late final BtcConnection connection;
    try {
      connection = await pending.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      unawaited(
        pending
            .then<void>(
              _closeConnection,
              onError: (Object error) {
                if (error is BtcConnectionException) {
                  _handlePairingFailure(device, generation);
                }
              },
            )
            .whenComplete(_scheduleRetry),
      );
      rethrow;
    } on BtcConnectionException {
      if (_handlePairingFailure(device, generation)) return;
      rethrow;
    }
    if (!_canConnect(generation)) {
      await _closeConnection(connection);
      return;
    }
    _connection = connection;
    if (!_disposed) {
      hardware.value = HardwareMonitorSnapshot(connected: isConnected);
      connected.value = isConnected;
    }
    _lastDevice = device;
    _stateSubscription = connection.stateStream.listen((state) {
      if (state == BtcConnectionState.disconnected) {
        _handleLinkLoss(connection);
      }
    });
    _inputSubscription = connection.input.listen(
      (bytes) {
        if (!identical(_connection, connection)) return;
        _receiveBytes(
          bytes,
          onReading: _publishReading,
          onProgress: _publishProgress,
          onStatus: _setStatus,
          onTestFinished: _publishTestFinished,
        );
      },
      onError: (Object error) => _handleLinkLoss(connection),
      onDone: () => _handleLinkLoss(connection),
    );
    _setStatus('ESP32 connected. Tap Run test.');
  }

  bool _handlePairingFailure(BtcDevice device, int generation) {
    if (_disposed ||
        generation != _generation ||
        device.bondState == BtcBondState.bonded) {
      return false;
    }
    _requiresUserAction = true;
    _setStatus(
      'Allow pairing with ESP32_SoilSensor, then reopen the app to connect.',
    );
    return true;
  }

  void _handleLinkLoss(BtcConnection connection) {
    if (!identical(_connection, connection)) return;
    _publishTestFinished(false);
    final cleanup = disconnect();
    _setStatus('ESP32 disconnected. Reconnecting automatically…');
    unawaited(cleanup.whenComplete(_scheduleRetry));
  }

  void _setStatus(String value) {
    if (!_disposed) status.value = value;
  }

  void _publishReading(SoilReadings reading) {
    lastReading = reading;
    isTestRunning = !reading.isFinal;
    if (!_disposed) _readings.add(reading);
  }

  void _publishProgress(SoilTestProgress value) {
    lastProgress = value;
    isTestRunning = true;
    if (!_disposed) _progress.add(value);
  }

  void _publishTestFinished(bool succeeded) {
    isTestRunning = false;
    if (!_disposed) _testFinished.add(succeeded);
  }

  void clearReadings() {
    if (isTestRunning) return;
    lastReading = null;
    lastProgress = null;
  }

  Future<void> startTest() async {
    final connection = _connection;
    if (connection == null || !connection.isConnected) {
      throw const SoilBluetoothException(
        'Connect to the ESP32 before running a test.',
      );
    }
    clearReadings();
    isTestRunning = true;
    try {
      await connection.output.writeLine('START', newline: '\n');
    } on Object {
      isTestRunning = false;
      rethrow;
    }
  }

  /// Stops the current test while keeping the ESP32 connected for the next one.
  Future<void> stopTest() async {
    final connection = _connection;
    if (connection == null || !connection.isConnected) return;
    await connection.output.writeLine('STOP', newline: '\n');
    isTestRunning = false;
  }

  /// Requests diagnostics without starting a soil test or saving a record.
  Future<void> requestHardwareStatus() async {
    final connection = _connection;
    if (connection == null || !connection.isConnected) {
      throw const SoilBluetoothException(
        'Connect to the ESP32 to check hardware.',
      );
    }
    await connection.output.writeLine('STATUS', newline: '\n');
  }

  void _receiveHardwareReport(String line) {
    try {
      final report = HardwareMonitorSnapshot.fromJson(
        jsonDecode(line),
        receivedAt: DateTime.now(),
      );
      if (report == null || _disposed || !isConnected) return;
      _hardwareExpiry?.cancel();
      hardware.value = report;
      _hardwareExpiry = Timer(hardwareStaleAfter, () {
        if (!_disposed && isConnected && identical(hardware.value, report)) {
          hardware.value = report.asStale();
        }
      });
    } on FormatException {
      // A truncated report must not change previously verified hardware state.
    }
  }

  void _receiveBytes(
    Uint8List bytes, {
    required ValueChanged<SoilReadings> onReading,
    required ValueChanged<SoilTestProgress> onProgress,
    required ValueChanged<String> onStatus,
    required ValueChanged<bool> onTestFinished,
  }) {
    _incoming += utf8.decode(bytes, allowMalformed: true);
    final lines = _incoming.split('\n');
    _incoming = lines.removeLast();
    // A broken sender must not accumulate an unlimited unterminated packet.
    if (_incoming.length > 16384) _incoming = '';

    for (final rawLine in lines) {
      _handleLine(
        rawLine.trim(),
        onReading: onReading,
        onProgress: onProgress,
        onStatus: onStatus,
        onTestFinished: onTestFinished,
      );
    }
  }

  void _handleLine(
    String line, {
    required ValueChanged<SoilReadings> onReading,
    required ValueChanged<SoilTestProgress> onProgress,
    required ValueChanged<String> onStatus,
    required ValueChanged<bool> onTestFinished,
  }) {
    if (line.isEmpty) return;

    if (line.startsWith('{')) {
      _receiveHardwareReport(line);
      return;
    }

    if (line == 'DEVICE_READY') {
      onStatus('ESP32_SoilSensor is ready. Tap Run test.');
      return;
    }
    if (line == 'TEST_STARTED') {
      isTestRunning = true;
      onStatus('Running 20 soil readings...');
      return;
    }
    if (line == 'TEST_STOPPED') {
      onStatus('ESP32 test stopped. Last live readings are kept.');
      onTestFinished(false);
      return;
    }
    if (line == 'TEST_BUSY') {
      isTestRunning = true;
      onStatus('The ESP32 is already running a soil test.');
      return;
    }
    if (line == 'RESULT_BEGIN') {
      _readingResult = true;
      _resultValues.clear();
      return;
    }
    if (line == 'RESULT_END') {
      _readingResult = false;
      onTestFinished(_publishResult(onReading, onStatus));
      return;
    }
    if (line == 'TEST_FINISHED') return;
    if (line == 'TEST_FAILED') {
      onStatus('ESP32 could not get a valid soil reading.');
      onTestFinished(false);
      return;
    }

    if (line.startsWith('LIVE:')) {
      _publishLiveReading(line.substring('LIVE:'.length), onReading);
      return;
    }

    final progressMatch = RegExp(r'^PROGRESS:(\d+)/(\d+)$').firstMatch(line);
    if (progressMatch != null) {
      final completed = int.parse(progressMatch.group(1)!);
      final total = int.parse(progressMatch.group(2)!);
      onProgress(SoilTestProgress(completed: completed, total: total));
      return;
    }

    if (!_readingResult) return;
    final separator = line.indexOf(':');
    if (separator < 1) return;
    final key = line.substring(0, separator).trim().toUpperCase();
    final value = double.tryParse(line.substring(separator + 1).trim());
    if (value != null && value.isFinite) {
      _resultValues[key] = value;
    } else {
      _resultValues.remove(key);
    }
  }

  bool _publishResult(
    ValueChanged<SoilReadings> onReading,
    ValueChanged<String> onStatus,
  ) {
    const requiredKeys = ['MOISTURE', 'PH', 'SALINITY', 'N', 'P', 'K'];
    if (requiredKeys.any((key) => !_resultValues.containsKey(key))) {
      onStatus(
        'The ESP32 sent an incomplete test result. Please run it again.',
      );
      return false;
    }

    onStatus('ESP32 test complete. Applying the final average result...');
    onReading(
      SoilReadings(
        moisture: _resultValues['MOISTURE']!,
        ph: _resultValues['PH']!,
        salinity: _resultValues['SALINITY'],
        nitrogen: _resultValues['N']!,
        phosphorus: _resultValues['P']!,
        potassium: _resultValues['K']!,
      ),
    );
    return true;
  }

  void _publishLiveReading(
    String payload,
    ValueChanged<SoilReadings> onReading,
  ) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;

      double? number(String key) {
        final value = decoded[key];
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value?.toString() ?? '');
        return parsed != null && parsed.isFinite ? parsed : null;
      }

      final moisture = number('moisture');
      final ph = number('ph');
      final salinity = number('salinity');
      final nitrogen = number('nitrogen');
      final phosphorus = number('phosphorus');
      final potassium = number('potassium');
      if (moisture == null ||
          ph == null ||
          salinity == null ||
          nitrogen == null ||
          phosphorus == null ||
          potassium == null) {
        return;
      }

      final sampleValue = decoded['sample'];
      final totalValue = decoded['total'];
      onReading(
        SoilReadings(
          moisture: moisture,
          ph: ph,
          salinity: salinity,
          nitrogen: nitrogen,
          phosphorus: phosphorus,
          potassium: potassium,
          isFinal: false,
          sampleNumber: sampleValue is num ? sampleValue.toInt() : null,
          totalSamples: totalValue is num ? totalValue.toInt() : null,
        ),
      );
    } on FormatException {
      // Ignore a malformed live packet; a later packet or final result can
      // still complete the test.
    }
  }

  Future<void> disconnect() async {
    final connection = _connection;
    _connection = null;
    _hardwareExpiry?.cancel();
    _hardwareExpiry = null;
    if (!_disposed) {
      hardware.value = const HardwareMonitorSnapshot.disconnected();
    }
    if (!_disposed) connected.value = false;
    isTestRunning = false;
    final cancelInput = _inputSubscription?.cancel();
    _inputSubscription = null;
    final cancelState = _stateSubscription?.cancel();
    _stateSubscription = null;
    _incoming = '';
    _readingResult = false;
    _resultValues.clear();
    await cancelInput;
    await cancelState;
    if (connection != null) await _closeConnection(connection);
  }

  Future<void> _closeConnection(BtcConnection connection) async {
    try {
      await connection.close();
    } on Object {
      // A lost native link may already be closed.
    } finally {
      connection.dispose();
    }
  }

  Future<void> stopAutomaticConnection() async {
    _automatic = false;
    _foreground = false;
    _skipPermissionResetOnResume = false;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _cancelDiscovery?.call();
    final cancelAdapter = _adapterSubscription?.cancel();
    _adapterSubscription = null;
    await cancelAdapter;
    await disconnect();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopAutomaticConnection();
    await _readings.close();
    await _progress.close();
    await _testFinished.close();
    status.dispose();
    connected.dispose();
    hardware.dispose();
  }
}

class SoilTestProgress {
  const SoilTestProgress({required this.completed, required this.total});

  final int completed;
  final int total;
}

class SoilReadings {
  const SoilReadings({
    this.salinity,
    required this.ph,
    required this.moisture,
    required this.nitrogen,
    required this.phosphorus,
    required this.potassium,
    this.soilType,
    this.isFinal = true,
    this.sampleNumber,
    this.totalSamples,
  });

  final double? salinity;
  final double ph;
  final double moisture;
  final double nitrogen;
  final double phosphorus;
  final double potassium;
  final String? soilType;
  final bool isFinal;
  final int? sampleNumber;
  final int? totalSamples;
}

class SoilBluetoothException implements Exception {
  const SoilBluetoothException(this.message);

  final String message;

  @override
  String toString() => message;
}
