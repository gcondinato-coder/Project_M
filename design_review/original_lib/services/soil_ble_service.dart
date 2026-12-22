import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

/// Bluetooth Classic (SPP) connection for the ESP32 `BluetoothSerial` sketch.
///
/// The filename is retained so existing screens can keep their import, but
/// this service intentionally uses Bluetooth Classic rather than BLE.
class SoilBleService {
  final FlutterClassicBluetooth _bluetooth = FlutterClassicBluetooth();

  BtcConnection? _connection;
  StreamSubscription<Uint8List>? _inputSubscription;
  StreamSubscription<BtcConnectionState>? _stateSubscription;
  String _incoming = '';
  bool _readingResult = false;
  final Map<String, double> _resultValues = {};

  bool get isConnected => _connection?.isConnected ?? false;

  /// Finds nearby Bluetooth Classic devices, including ESP32_SoilSensor.
  Future<List<BtcDevice>> scanForDevices({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (!await _bluetooth.isSupported()) {
      throw const SoilBluetoothException(
        'This phone does not support Bluetooth Classic.',
      );
    }

    if (!await _bluetooth.isEnabled()) {
      final enabled = await _bluetooth.enableBluetooth();
      if (!enabled || !await _bluetooth.isEnabled()) {
        throw const SoilBluetoothException(
          'Turn on Bluetooth and allow permission, then try again.',
        );
      }
    }

    final devicesByAddress = <String, BtcDevice>{};
    for (final device in await _bluetooth.getPairedDevices()) {
      devicesByAddress[device.address] = device;
    }
    for (final device in await _bluetooth.scan(timeout: timeout)) {
      final current = devicesByAddress[device.address];
      devicesByAddress[device.address] = current?.mergedWith(device) ?? device;
    }

    final devices = devicesByAddress.values.toList()
      ..sort((first, second) {
        final firstIsEsp32 = first.displayName.toLowerCase().contains('esp32');
        final secondIsEsp32 = second.displayName.toLowerCase().contains(
          'esp32',
        );
        if (firstIsEsp32 != secondIsEsp32) return firstIsEsp32 ? -1 : 1;
        return first.displayName.compareTo(second.displayName);
      });
    return devices;
  }

  Future<void> connectToDevice(
    BtcDevice device, {
    required ValueChanged<SoilReadings> onReading,
    required ValueChanged<SoilTestProgress> onProgress,
    required ValueChanged<String> onStatus,
    required ValueChanged<bool> onTestFinished,
    ValueChanged<bool>? onConnectionChanged,
  }) async {
    await disconnect();

    // BluetoothSerial on ESP32 exposes the standard SPP/RFCOMM service.
    final connection = await _bluetooth.connect(
      address: device.address,
      timeout: const Duration(seconds: 15),
    );
    _connection = connection;
    _stateSubscription = connection.stateStream.listen((state) {
      if (state == BtcConnectionState.disconnected) {
        onConnectionChanged?.call(false);
      }
    });
    _inputSubscription = connection.input.listen(
      (bytes) {
        _receiveBytes(
          bytes,
          onReading: onReading,
          onProgress: onProgress,
          onStatus: onStatus,
          onTestFinished: onTestFinished,
        );
      },
      onError: (_, _) {
        onStatus('The Bluetooth connection to the ESP32 was lost.');
        onTestFinished(false);
        onConnectionChanged?.call(false);
      },
      onDone: () => onConnectionChanged?.call(false),
    );

    onConnectionChanged?.call(true);
    onStatus('Connected to ${device.displayName}. Ready to run the soil test.');
  }

  Future<void> startTest() async {
    final connection = _connection;
    if (connection == null || !connection.isConnected) {
      throw const SoilBluetoothException(
        'Connect to the ESP32 before running a test.',
      );
    }
    await connection.output.writeLine('START', newline: '\n');
  }

  /// Sends the optional STOP command used by firmware that supports it.
  /// The current device firmware can ignore this safely; disconnecting is
  /// still performed by the screen immediately after this write.
  Future<void> stopTest() async {
    final connection = _connection;
    if (connection == null || !connection.isConnected) return;
    await connection.output.writeLine('STOP', newline: '\n');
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

    if (line == 'DEVICE_READY') {
      onStatus('ESP32_SoilSensor is ready. Tap Run test.');
      return;
    }
    if (line == 'TEST_STARTED') {
      onStatus('Running 20 soil readings...');
      return;
    }
    if (line == 'TEST_STOPPED') {
      onStatus('ESP32 test stopped. Last live readings are kept.');
      onTestFinished(false);
      return;
    }
    if (line == 'TEST_BUSY') {
      onStatus('The ESP32 is already running a soil test.');
      onTestFinished(false);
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
    if (value != null) _resultValues[key] = value;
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
        if (value is num) return value.toDouble();
        return double.tryParse(value?.toString() ?? '');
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
    await _inputSubscription?.cancel();
    _inputSubscription = null;
    await _stateSubscription?.cancel();
    _stateSubscription = null;

    final connection = _connection;
    _connection = null;
    if (connection != null) {
      await connection.close();
      connection.dispose();
    }
    _incoming = '';
    _readingResult = false;
    _resultValues.clear();
  }

  Future<void> dispose() => disconnect();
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
