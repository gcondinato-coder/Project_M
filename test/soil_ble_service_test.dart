import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:projectm/main.dart' show MyApp;
import 'package:projectm/models/hardware_monitor.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/field_tutorial_controller.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:projectm/services/soil_sync_service.dart';
import 'package:projectm/soil_test_screen.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sensor = BtcDevice(
  address: 'AA:BB:CC:DD:EE:01',
  name: 'ESP32_SoilSensor',
  bondState: BtcBondState.bonded,
);

const _otherDevice = BtcDevice(
  address: 'AA:BB:CC:DD:EE:02',
  name: 'ESP32_WeatherStation',
  bondState: BtcBondState.bonded,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FlutterClassicBluetoothPlatform originalPlatform;
  late _FakeBluetoothPlatform platform;
  late SoilBleService service;
  late GeolocatorPlatform originalGeolocator;

  setUp(() {
    originalPlatform = FlutterClassicBluetoothPlatform.instance;
    platform = _FakeBluetoothPlatform();
    FlutterClassicBluetoothPlatform.instance = platform;
    service = SoilBleService();
    originalGeolocator = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _UnavailableGeolocator();
  });

  tearDown(() async {
    await LocationService.shared.stopAutomaticTracking();
    GeolocatorPlatform.instance = originalGeolocator;
    FlutterClassicBluetoothPlatform.instance = originalPlatform;
  });

  void testBluetooth(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await _pumpOperation(tester, service.dispose());
        await _pumpOperation(
          tester,
          SoilBleService.shared.stopAutomaticConnection(),
        );
        await _pumpOperation(tester, platform.dispose());
      }
    });
  }

  testBluetooth('connects to the paired soil sensor without a scan', (
    tester,
  ) async {
    platform.pairedDevices = [_otherDevice, _sensor];
    await _pumpOperation(tester, service.startAutomaticConnection());

    expect(service.isConnected, isTrue);
    expect(platform.connectAddresses, [_sensor.address]);
    expect(platform.discoveryStarts, 0);
    expect(platform.enableRequests, 0);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  String hardwarePacket({String soilStatus = 'working'}) =>
      '${jsonEncode({
        'type': 'hardware',
        'components': {
          'npk_sensor': {'status': 'unknown', 'detail': 'Not configured'},
          'soil_sensor': {'status': soilStatus, 'detail': 'Probe check'},
          'max485_soil': {'status': soilStatus == 'working' ? 'working' : 'unknown', 'detail': 'Soil channel check'},
          'max485_npk': {'status': 'unknown', 'detail': 'NPK not configured'},
          'esp32': {'status': 'working', 'detail': 'Firmware responding'},
          'battery': {'status': 'working', 'detail': 'Voltage checked', 'voltage': 12.4},
        },
      })}\r\n';

  testBluetooth('hardware checks do not start or publish a soil test', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    final readings = <SoilReadings>[];
    final subscription = service.readings.listen(readings.add);
    try {
      expect(
        service.hardware.value.component(HardwarePart.esp32).health,
        HardwareHealth.working,
      );
      expect(
        service.hardware.value.component(HardwarePart.soilSensor).health,
        HardwareHealth.unknown,
      );
      await _pumpOperation(tester, service.requestHardwareStatus());
      connection.receive(hardwarePacket(soilStatus: 'fault'));
      await tester.pump();

      expect(connection.commands, ['STATUS\n']);
      expect(service.isTestRunning, isFalse);
      expect(readings, isEmpty);
      expect(service.lastReading, isNull);
      expect(
        service.hardware.value.component(HardwarePart.soilSensor).health,
        HardwareHealth.fault,
      );
      expect(
        service.hardware.value.component(HardwarePart.max485Soil).health,
        HardwareHealth.unknown,
      );
      expect(
        service.hardware.value.component(HardwarePart.battery).voltage,
        12.4,
      );
    } finally {
      await _pumpOperation(tester, subscription.cancel());
    }
  });

  testBluetooth(
    'fragmented hardware reports interleave with final soil results',
    (tester) async {
      await _pumpOperation(tester, service.startAutomaticConnection());
      final connection = platform.connections.single;
      final report = hardwarePacket();
      connection.receive('TEST_STARTED\nRESULT_BEGIN\nMOISTURE:42\nPH:6.5\n');
      connection.receive(report.substring(0, 37));
      expect(service.hardware.value.updatedAt, isNull);
      connection.receive(
        '${report.substring(37)}SALINITY:1.2\nN:10\nP:20\nK:30\nRESULT_END\n',
      );
      await tester.pump();

      expect(
        service.hardware.value.component(HardwarePart.soilSensor).health,
        HardwareHealth.working,
      );
      expect(service.lastReading?.moisture, 42);
      expect(service.lastReading?.potassium, 30);
      expect(service.isTestRunning, isFalse);
    },
  );

  testBluetooth('invalid hardware packets cannot keep old checks fresh', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    connection.receive(hardwarePacket());
    final report = service.hardware.value;
    await _pumpTime(tester, const Duration(seconds: 10));
    connection.receive(
      '{broken json}\n{"type":"hardware","components":{"soil_sensor":{"status":"green"}}}\n',
    );
    expect(service.hardware.value, same(report));
    await _pumpTime(tester, const Duration(seconds: 6));

    expect(service.hardware.value.stale, isTrue);
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.stale,
    );
    expect(
      service.hardware.value.component(HardwarePart.battery).voltage,
      isNull,
    );
    connection.receive(hardwarePacket());
    expect(service.hardware.value.stale, isFalse);
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.working,
    );
  });

  testBluetooth('a partial snapshot clears omitted component checks', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    connection.receive(hardwarePacket());
    connection.receive(
      '{"type":"hardware","components":{"soil_sensor":{"status":"fault","detail":"No response"}}}\n',
    );
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.fault,
    );
    expect(
      service.hardware.value.component(HardwarePart.battery).health,
      HardwareHealth.unknown,
    );
    expect(
      service.hardware.value.component(HardwarePart.max485Soil).health,
      HardwareHealth.unknown,
    );
  });

  testBluetooth('reconnect clears reports and unfinished hardware input', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    connection.receive(hardwarePacket());
    connection.receive('{"type":"hardware","components":');
    final cleanup = service.disconnect();
    expect(service.hardware.value.connected, isFalse);
    for (final part in HardwarePart.values) {
      expect(
        service.hardware.value.component(part).health,
        HardwareHealth.disconnected,
      );
    }
    await _pumpOperation(tester, cleanup);
    await _pumpOperation(tester, service.resumeAutomaticConnection());
    expect(service.hardware.value.updatedAt, isNull);
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.unknown,
    );
    platform.connections.last.receive(hardwarePacket());
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.working,
    );
  });

  testBluetooth('oversized incomplete input cannot block the next report', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    connection.receive('x' * 20000);
    connection.receive(hardwarePacket());
    expect(
      service.hardware.value.component(HardwarePart.soilSensor).health,
      HardwareHealth.working,
    );
  });

  testBluetooth(
    'does not connect to another ESP32 instead of the soil sensor',
    (tester) async {
      platform.pairedDevices = [_otherDevice];
      platform.discoveredDevices = [_otherDevice];

      final attempt = service.startAutomaticConnection();
      await _drainOperations(tester);
      await _pumpTime(tester, const Duration(seconds: 15));
      await _pumpOperation(tester, attempt);

      expect(service.isConnected, isFalse);
      expect(platform.connectAddresses, isEmpty);
      expect(platform.discoveryStarts, greaterThanOrEqualTo(1));
      await _pumpOperation(tester, service.stopAutomaticConnection());
    },
  );

  testBluetooth('a discovered soil sensor connects immediately', (
    tester,
  ) async {
    platform.pairedDevices = [];
    platform.discoveredDevices = [_otherDevice, _sensor];
    var attemptFinished = false;

    final attempt = service.startAutomaticConnection().whenComplete(() {
      attemptFinished = true;
    });
    await _drainOperations(tester);
    await _pumpOperation(tester, attempt);

    // No virtual time has passed, so discovery must finish on the sensor event
    // instead of waiting for the eight-second discovery timeout.
    expect(attemptFinished, isTrue);
    expect(service.isConnected, isTrue);
    expect(platform.connectAddresses, [_sensor.address]);
    expect(platform.discoveryStarts, 1);
    expect(platform.discoveryStops, 1);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('a declined first pairing waits for a genuine app resume', (
    tester,
  ) async {
    platform.pairedDevices = [];
    platform.discoveredDevices = [
      BtcDevice(address: _sensor.address, name: 'ESP32_SoilSensor'),
    ];
    platform.connectOverride = (_) async {
      throw const BtcConnectionException('Pairing cancelled');
    };

    await _pumpOperation(tester, service.startAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(platform.connectAddresses, [_sensor.address]);
    expect(service.isConnected, isFalse);

    platform.connectOverride = null;
    service.pauseAutomaticConnection();
    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.connectAddresses, [_sensor.address, _sensor.address]);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('discovery permission denial does not request a scan stop', (
    tester,
  ) async {
    platform.pairedDevices = [];
    platform.discoveryError = const BtcPermissionException(
      'Discovery permission denied',
    );

    await _pumpOperation(tester, service.startAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(platform.discoveryStarts, 1);
    expect(platform.discoveryStops, 0);
    expect(platform.connectAddresses, isEmpty);
    expect(service.isConnected, isFalse);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('requests Bluetooth enable before connecting when it is off', (
    tester,
  ) async {
    platform.enabled = false;

    await _pumpOperation(tester, service.startAutomaticConnection());

    expect(platform.enableRequests, 1);
    expect(platform.enabled, isTrue);
    expect(service.isConnected, isTrue);
    expect(platform.connectAddresses, [_sensor.address]);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('an enable denial does not repeat until the app resumes', (
    tester,
  ) async {
    platform.enabled = false;
    platform.acceptEnable = false;

    await _pumpOperation(tester, service.startAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));
    await _pumpOperation(tester, service.startAutomaticConnection());

    expect(platform.enableRequests, 1);
    expect(platform.connectAddresses, isEmpty);
    expect(service.isConnected, isFalse);

    service.pauseAutomaticConnection();
    platform.acceptEnable = true;
    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.enableRequests, 2);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('resuming after a cancelled enable dialog does not reopen it', (
    tester,
  ) async {
    platform.enabled = false;
    final pendingEnable = Completer<bool>();
    platform.enableOverride = () => pendingEnable.future;
    final attempt = service.startAutomaticConnection();
    await _drainOperations(tester);
    expect(platform.enableRequests, 1);

    service.pauseAutomaticConnection();
    pendingEnable.complete(false);
    await _pumpOperation(tester, attempt);
    await _pumpOperation(tester, service.resumeAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(platform.enableRequests, 1);
    expect(service.isConnected, isFalse);

    // A later real app close/open can ask again after the dialog's own resume.
    service.pauseAutomaticConnection();
    platform.enableOverride = null;
    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.enableRequests, 2);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('a permission dialog resume does not repeat a denied request', (
    tester,
  ) async {
    final pendingPairedDevices = Completer<List<BtcDevice>>();
    platform.pairedDevicesOverride = () => pendingPairedDevices.future;
    final attempt = service.startAutomaticConnection();
    await _drainOperations(tester);
    expect(platform.pairedDeviceRequests, 1);

    service.pauseAutomaticConnection();
    pendingPairedDevices.completeError(
      const BtcPermissionException('Bluetooth permission denied'),
    );
    await _pumpOperation(tester, attempt);
    await _pumpOperation(tester, service.resumeAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(platform.pairedDeviceRequests, 1);
    expect(service.isConnected, isFalse);

    service.pauseAutomaticConnection();
    platform.pairedDevicesOverride = null;
    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.pairedDeviceRequests, 2);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('turning Bluetooth off while the app is open requests enable', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());

    platform.setEnabled(false);
    await _drainOperations(tester);
    await _pumpTime(tester, const Duration(seconds: 30));
    await _drainOperations(tester);

    expect(platform.enableRequests, 1);
    expect(platform.enabled, isTrue);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('permission denial waits for resume before requesting again', (
    tester,
  ) async {
    platform.pairedDevicesError = const BtcPermissionException(
      'Bluetooth permission denied',
    );

    await _pumpOperation(tester, service.startAutomaticConnection());
    await _pumpTime(tester, const Duration(minutes: 1));
    await _pumpOperation(tester, service.startAutomaticConnection());

    expect(platform.pairedDeviceRequests, 1);
    expect(platform.connectAddresses, isEmpty);

    service.pauseAutomaticConnection();
    platform.pairedDevicesError = null;
    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.pairedDeviceRequests, 2);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('reconnects after the sensor connection is lost', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final firstConnection = platform.connections.single;

    firstConnection.loseConnection();
    await _drainOperations(tester);
    await _pumpTime(tester, const Duration(seconds: 30));
    await _drainOperations(tester);

    expect(platform.connectAddresses, [_sensor.address, _sensor.address]);
    expect(service.isConnected, isTrue);
    expect(firstConnection.closeCalls, 1);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('pausing suppresses reconnects and resuming connects again', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    service.pauseAutomaticConnection();
    platform.connections.single.loseConnection();
    await _drainOperations(tester);
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(platform.connectAddresses, [_sensor.address]);

    await _pumpOperation(tester, service.resumeAutomaticConnection());

    expect(platform.connectAddresses, [_sensor.address, _sensor.address]);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('stopping automatic connection closes a late connect result', (
    tester,
  ) async {
    final pendingConnection = Completer<BtcConnection>();
    platform.connectOverride = (_) => pendingConnection.future;
    final attempt = service.startAutomaticConnection();
    await _drainOperations(tester);
    expect(platform.connectAddresses, [_sensor.address]);

    await _pumpOperation(tester, service.stopAutomaticConnection());
    final lateConnection = platform.createConnection(_sensor.address);
    pendingConnection.complete(lateConnection);
    await _pumpOperation(tester, attempt);
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(service.isConnected, isFalse);
    expect(lateConnection.closeCalls, 1);
    expect(platform.connectAddresses, [_sensor.address]);
  });

  testBluetooth('connection timeout closes a late link before retrying', (
    tester,
  ) async {
    final pendingConnection = Completer<BtcConnection>();
    platform.connectOverride = (_) => pendingConnection.future;
    final attempt = service.startAutomaticConnection();
    await _drainOperations(tester);

    await _pumpTime(tester, const Duration(seconds: 15));
    await _pumpOperation(tester, attempt);
    await _pumpTime(tester, const Duration(minutes: 1));

    expect(service.isConnected, isFalse);
    expect(platform.connectAddresses, [_sensor.address]);

    platform.connectOverride = null;
    final lateConnection = platform.createConnection(_sensor.address);
    pendingConnection.complete(lateConnection);
    await _drainOperations(tester);

    expect(lateConnection.closeCalls, 1);
    expect(service.isConnected, isFalse);

    await _pumpTime(tester, const Duration(seconds: 5));
    await _drainOperations(tester);

    expect(platform.connectAddresses, [_sensor.address, _sensor.address]);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth(
    'disposing during a pending connection releases the late link',
    (tester) async {
      final pendingConnection = Completer<BtcConnection>();
      platform.connectOverride = (_) => pendingConnection.future;
      final attempt = service.startAutomaticConnection();
      await _drainOperations(tester);

      await _pumpOperation(tester, service.dispose());
      final lateConnection = platform.createConnection(_sensor.address);
      pendingConnection.complete(lateConnection);
      await _pumpOperation(tester, attempt);
      await _pumpTime(tester, const Duration(minutes: 1));

      expect(service.isConnected, isFalse);
      expect(lateConnection.closeCalls, 1);
      expect(platform.connectAddresses, [_sensor.address]);
    },
  );

  testBluetooth('Stop sends the firmware command and keeps the link usable', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;

    await _pumpOperation(tester, service.startTest());
    await _pumpOperation(tester, service.stopTest());
    await _pumpOperation(tester, service.startTest());

    expect(connection.commands, ['START\n', 'STOP\n', 'START\n']);
    expect(connection.closeCalls, 0);
    expect(service.isConnected, isTrue);
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth(
    'shared readings preserve partial packets and the final result',
    (tester) async {
      final readings = <SoilReadings>[];
      final finished = <bool>[];
      final readingSubscription = service.readings.listen(readings.add);
      final finishedSubscription = service.testFinished.listen(finished.add);
      await _pumpOperation(tester, service.startAutomaticConnection());
      await _pumpOperation(tester, service.startTest());
      final connection = platform.connections.single;

      connection.receive('LIVE:{"moisture":42,"ph":6.5,"salinity":1.2,');
      await _drainOperations(tester);
      expect(readings, isEmpty);

      connection.receive(
        '"nitrogen":10,"phosphorus":20,"potassium":30,'
        '"sample":1,"total":20}\nPROGRESS:1/20\n',
      );
      await _drainOperations(tester);
      expect(readings.single.moisture, 42);
      expect(readings.single.isFinal, isFalse);
      expect(service.lastProgress?.completed, 1);
      expect(service.isTestRunning, isTrue);

      connection.receive(
        'RESULT_BEGIN\nMOISTURE:43\nPH:6.6\nSALINITY:1.3\n'
        'N:11\nP:21\nK:31\nRESULT_END\nTEST_FINISHED\n',
      );
      await _drainOperations(tester);

      expect(readings, hasLength(2));
      expect(service.lastReading?.moisture, 43);
      expect(service.lastReading?.isFinal, isTrue);
      expect(finished, [true]);
      expect(service.isTestRunning, isFalse);
      expect(service.isConnected, isTrue);
      await _pumpOperation(tester, readingSubscription.cancel());
      await _pumpOperation(tester, finishedSubscription.cancel());
      await _pumpOperation(tester, service.stopAutomaticConnection());
    },
  );

  testBluetooth('non-finite live packets do not change readings or run state', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    final readings = <SoilReadings>[];
    final subscription = service.readings.listen(readings.add);
    try {
      for (final value in ['NaN', 'Infinity', '-Infinity']) {
        connection.receive(
          'LIVE:${jsonEncode({'moisture': value, 'ph': 6.5, 'salinity': 1.2, 'nitrogen': 10, 'phosphorus': 20, 'potassium': 30, 'sample': 1, 'total': 20})}\n',
        );
        await _drainOperations(tester);
        expect(readings, isEmpty);
        expect(service.lastReading, isNull);
        expect(service.isTestRunning, isFalse);
      }

      await _pumpOperation(tester, service.startTest());
      connection.receive(
        'LIVE:{"moisture":42,"ph":"NaN","salinity":1.2,'
        '"nitrogen":10,"phosphorus":20,"potassium":30}\n',
      );
      await _drainOperations(tester);
      expect(readings, isEmpty);
      expect(service.lastReading, isNull);
      expect(service.isTestRunning, isTrue);
    } finally {
      await _pumpOperation(tester, subscription.cancel());
    }
  });

  testBluetooth('non-finite final results fail without publishing an average', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    final connection = platform.connections.single;
    final readings = <SoilReadings>[];
    final finished = <bool>[];
    final readingSubscription = service.readings.listen(readings.add);
    final finishedSubscription = service.testFinished.listen(finished.add);
    try {
      for (final value in ['NaN', 'Infinity', '-Infinity']) {
        await _pumpOperation(tester, service.startTest());
        connection.receive(
          'RESULT_BEGIN\nMOISTURE:43\nPH:6.6\nPH:$value\n'
          'SALINITY:1.3\nN:11\nP:21\nK:31\nRESULT_END\n',
        );
        await _drainOperations(tester);
        expect(readings, isEmpty);
        expect(service.lastReading, isNull);
        expect(finished.last, isFalse);
        expect(service.isTestRunning, isFalse);
        expect(service.status.value, contains('incomplete test result'));
      }
      expect(finished, [false, false, false]);

      await _pumpOperation(tester, service.startTest());
      connection.receive(
        'RESULT_BEGIN\nMOISTURE:43\nPH:6.6\nSALINITY:1.3\n'
        'N:11\nP:21\nK:31\nRESULT_END\n',
      );
      await _drainOperations(tester);
      expect(readings.single.ph, 6.6);
      expect(finished.last, isTrue);
    } finally {
      await _pumpOperation(tester, readingSubscription.cancel());
      await _pumpOperation(tester, finishedSubscription.cancel());
    }
  });

  testBluetooth('live packets after reconnect retain a running firmware test', (
    tester,
  ) async {
    await _pumpOperation(tester, service.startAutomaticConnection());
    await _pumpOperation(tester, service.startTest());
    platform.connections.single.loseConnection();
    await _drainOperations(tester);
    await _pumpTime(tester, const Duration(seconds: 30));
    expect(platform.connections, hasLength(2));

    final finished = <bool>[];
    final finishedSubscription = service.testFinished.listen(finished.add);
    platform.connections.last.receive(
      'LIVE:{"moisture":42,"ph":6.5,"salinity":1.2,'
      '"nitrogen":10,"phosphorus":20,"potassium":30,'
      '"sample":4,"total":20}\nPROGRESS:4/20\nTEST_BUSY\n',
    );
    await _drainOperations(tester);

    expect(service.isTestRunning, isTrue);
    expect(service.lastReading?.isFinal, isFalse);
    expect(service.lastProgress?.completed, 4);
    expect(finished, isEmpty);
    await _pumpOperation(tester, finishedSubscription.cancel());
    await _pumpOperation(tester, service.stopAutomaticConnection());
  });

  testBluetooth('opening MyApp connects and genuine resume reconnects', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final sharedService = SoilBleService.shared;
    try {
      await tester.pumpWidget(const MyApp());
      await _drainOperations(tester);

      expect(find.byType(SoilTestScreen), findsNothing);
      expect(sharedService.isConnected, isTrue);
      expect(platform.connectAddresses, [_sensor.address]);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      platform.connections.single.loseConnection();
      await _drainOperations(tester);
      await _pumpTime(tester, const Duration(minutes: 1));

      expect(platform.connectAddresses, [_sensor.address]);
      expect(sharedService.isConnected, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _drainOperations(tester);

      expect(platform.connectAddresses, [_sensor.address, _sensor.address]);
      expect(sharedService.isConnected, isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await _drainOperations(tester);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testBluetooth('Test Soil connects automatically and closing keeps its link', (
    tester,
  ) async {
    final sharedService = SoilBleService.shared;
    await _pumpOperation(tester, sharedService.stopAutomaticConnection());

    await tester.pumpWidget(
      const MaterialApp(
        home: SoilTestScreen(
          area: SamplingArea(
            id: 'temporary_hardware_test',
            name: 'Hardware Test',
            latitude: 0,
            longitude: 0,
          ),
          isTemporaryHardwareTest: true,
        ),
      ),
    );
    await _drainOperations(tester);

    expect(find.text('Connect ESP32'), findsNothing);
    expect(find.text('Disconnect'), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(sharedService.isConnected, isTrue);
    await tester.scrollUntilVisible(find.text('Run test'), 150);
    final runButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Run test'),
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      ),
    );
    expect(runButton.onPressed, isNotNull);
    await tester.ensureVisible(find.text('Run test'));
    await tester.tap(find.text('Run test'));
    await _drainOperations(tester);

    final connection = platform.connections.single;
    expect(connection.commands, ['START\n']);

    await tester.pumpWidget(const SizedBox.shrink());
    await _drainOperations(tester);

    expect(sharedService.isConnected, isTrue);
    expect(sharedService.isTestRunning, isTrue);
    expect(connection.closeCalls, 0);
    expect(connection.commands, ['START\n']);
    await _pumpOperation(tester, sharedService.stopAutomaticConnection());
  });

  testBluetooth(
    'Simulate gives a result even when Bluetooth enable is denied',
    (tester) async {
      platform.enabled = false;
      platform.acceptEnable = false;
      await _openHardwareTest(tester);

      expect(SoilBleService.shared.isConnected, isFalse);
      expect(_actionButton(tester, 'Run test').onPressed, isNull);
      expect(_actionButton(tester, 'Simulate').onPressed, isNotNull);
      await tester.ensureVisible(find.text('Simulate'));
      await tester.tap(find.text('Simulate'));
      await _drainOperations(tester);

      await tester.scrollUntilVisible(find.text('32.0 ppt'), -150);
      expect(find.text('32.0 ppt'), findsOneWidget);
      expect(find.text('7.8'), findsOneWidget);
      expect(find.text('95.0 %'), findsOneWidget);
      expect(find.text('1450.0 mg/kg'), findsOneWidget);
      expect(find.text('14.5 mg/kg'), findsOneWidget);
      expect(find.text('290.0 mg/kg'), findsOneWidget);
      expect(find.text('Simulated result'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Rhizophora mucronata'), -150);
      expect(find.text('Rhizophora mucronata'), findsOneWidget);
      expect(platform.connectAddresses, isEmpty);
      expect(platform.connections, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await _drainOperations(tester);
    },
  );

  testBluetooth(
    'redo starts one fresh hardware test and clears the old result',
    (tester) async {
      await _openHardwareTest(tester);
      final connection = platform.connections.single;
      final run = find.byKey(const ValueKey('soil_run_test'));
      await tester.ensureVisible(run);
      await tester.tap(run);
      await _drainOperations(tester);
      connection.receive(
        'RESULT_BEGIN\nMOISTURE:95\nPH:7.8\nSALINITY:32\n'
        'N:1450\nP:14.5\nK:290\nRESULT_END\nTEST_FINISHED\n',
      );
      await _drainOperations(tester);
      final redo = find.byKey(const ValueKey('soil_redo_test'));
      await tester.scrollUntilVisible(redo, 150);
      await tester.tap(redo);
      await tester.tap(redo);
      await _drainOperations(tester);

      expect(connection.commands, ['START\n', 'START\n']);
      expect(SoilBleService.shared.lastReading, isNull);
      expect(SoilBleService.shared.lastProgress, isNull);
      expect(SoilBleService.shared.isTestRunning, isTrue);
      expect(find.byKey(const ValueKey('soil_save_test')), findsNothing);
      expect(redo, findsNothing);
      expect(find.text('32.0 ppt'), findsNothing);
      connection.receive(
        'RESULT_BEGIN\nMOISTURE:70\nPH:7.3\nSALINITY:28\n'
        'N:900\nP:9\nK:180\nRESULT_END\nTEST_FINISHED\n',
      );
      await _drainOperations(tester);
      expect(find.text('28.0 ppt'), findsOneWidget);
      expect(find.text('32.0 ppt'), findsNothing);
      final save = find.byKey(const ValueKey('soil_save_test'));
      await tester.scrollUntilVisible(save, 150);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(await tester.runAsync(FieldDataStore.loadTests), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _drainOperations(tester);
    },
  );

  testBluetooth('redo keeps simulations in simulation mode without saving', (
    tester,
  ) async {
    platform.enabled = false;
    platform.acceptEnable = false;
    await _openHardwareTest(tester);
    await tester.tap(find.byKey(const ValueKey('soil_simulate_test')));
    await _drainOperations(tester);
    final redo = find.byKey(const ValueKey('soil_redo_test'));
    await tester.scrollUntilVisible(redo, 150);
    await tester.tap(redo);
    await _drainOperations(tester);

    expect(find.text('New simulated readings are ready.'), findsOneWidget);
    expect(find.text('Simulated result'), findsOneWidget);
    expect(find.text('32.0 ppt'), findsOneWidget);
    expect(platform.connections, isEmpty);
    expect(SoilBleService.shared.isTestRunning, isFalse);
    expect(await tester.runAsync(FieldDataStore.loadTests), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await _drainOperations(tester);
  });

  testBluetooth('physical readings replace the simulated result source', (
    tester,
  ) async {
    await _openHardwareTest(tester);
    final connection = platform.connections.single;
    await tester.ensureVisible(find.text('Simulate'));
    await tester.tap(find.text('Simulate'));
    await _drainOperations(tester);
    expect(find.text('Simulated result'), findsOneWidget);

    connection.receive(
      'LIVE:{"moisture":94,"ph":7.7,"salinity":31,'
      '"nitrogen":1440,"phosphorus":14,"potassium":280,'
      '"sample":1,"total":20}\nPROGRESS:1/20\n',
    );
    await _drainOperations(tester);

    expect(find.text('Simulated result'), findsNothing);
    expect(find.text('Save simulated test'), findsNothing);
    expect(find.text('Save test on this phone'), findsNothing);
    expect(_actionButton(tester, 'Simulate').onPressed, isNull);
    connection.receive(
      'RESULT_BEGIN\nMOISTURE:94\nPH:7.7\nSALINITY:31\n'
      'N:1440\nP:14\nK:280\nRESULT_END\nTEST_FINISHED\n',
    );
    await _drainOperations(tester);

    await tester.scrollUntilVisible(find.text('31.0 ppt'), -150);
    expect(find.text('31.0 ppt'), findsOneWidget);
    expect(find.text('Simulated result'), findsNothing);
    await tester.scrollUntilVisible(find.text('Save test on this phone'), 150);
    expect(find.text('Save test on this phone'), findsOneWidget);
    expect(connection.commands, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await _drainOperations(tester);
  });

  testBluetooth(
    'Simulate sends no ESP32 command and pauses during a real test',
    (tester) async {
      await _openHardwareTest(tester);
      final connection = platform.connections.single;
      await tester.ensureVisible(find.text('Simulate'));
      await tester.tap(find.text('Simulate'));
      await _drainOperations(tester);

      expect(connection.commands, isEmpty);
      expect(SoilBleService.shared.isTestRunning, isFalse);
      await tester.scrollUntilVisible(find.text('Run test'), 150);
      await tester.tap(find.text('Run test'));
      await _drainOperations(tester);

      expect(connection.commands, ['START\n']);
      expect(_actionButton(tester, 'Simulate').onPressed, isNull);
      expect(find.text('Simulated result'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _drainOperations(tester);
    },
  );

  testBluetooth(
    'a framed soil tutorial requires fresh hardware readings and saves the hardware result',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const area = SamplingArea(
        id: 'practice-hardware-pin',
        name: 'Practice hardware pin',
        latitude: 7.8,
        longitude: 125,
      );
      final tutorial = FieldTutorialController()
        ..start()
        ..setPracticeArea(area)
        ..advanceTo(FieldTutorialStage.navigationReadings);
      final shared = SoilBleService.shared;
      await _pumpOperation(tester, shared.stopAutomaticConnection());
      shared.clearReadings();
      await _pumpOperation(tester, shared.startAutomaticConnection());
      final connection = platform.connections.single;
      LocationService.shared.position = Position(
        latitude: area.latitude,
        longitude: area.longitude,
        timestamp: DateTime.now(),
        accuracy: 3,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
      try {
        // A result from before this screen opened cannot finish its tutorial.
        connection.receive(
          'RESULT_BEGIN\nMOISTURE:70\nPH:7.3\nSALINITY:28\n'
          'N:900\nP:9\nK:180\nRESULT_END\nTEST_FINISHED\n',
        );
        await _drainOperations(tester);
        expect(shared.lastReading, isNotNull);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => SoilTestScreen(
                        area: area,
                        isTemporaryHardwareTest: true,
                        tutorial: tutorial,
                      ),
                    ),
                  ),
                  child: const Text('Open hardware practice'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open hardware practice'));
        await _pumpTutorialFrames(tester);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(find.text('Step 1 of 5'), findsOneWidget);
        expect(find.text('7.3'), findsNothing);
        final save = find.byKey(const ValueKey('soil_save_test'));
        final review = find.byKey(
          const ValueKey('tutorial_review_recommendation'),
        );
        expect(save, findsNothing);
        expect(review, findsNothing);

        // A second unsolicited result is also ignored until Run is tapped.
        connection.receive(
          'RESULT_BEGIN\nMOISTURE:70\nPH:7.3\nSALINITY:28\n'
          'N:900\nP:9\nK:180\nRESULT_END\nTEST_FINISHED\n',
        );
        await _drainOperations(tester);
        expect(tutorial.stage, FieldTutorialStage.navigationReadings);
        expect(review, findsNothing);
        final run = find.byKey(const ValueKey('soil_run_test'));
        expect(run.hitTestable(), findsOneWidget);
        await tester.tap(run);
        await _pumpTutorialFrames(tester);
        expect(connection.commands, ['START\n']);
        expect(find.text('Step 2 of 5'), findsOneWidget);
        expect(find.text('Next'), findsNothing);
        final stop = find.text('Stop test');
        expect(stop.hitTestable(), findsOneWidget);
        await tester.tap(stop);
        await _pumpTutorialFrames(tester);
        expect(find.text('Step 1 of 5'), findsOneWidget);
        expect(review, findsNothing);
        expect(run.hitTestable(), findsOneWidget);
        await tester.tap(run);
        await _pumpTutorialFrames(tester);
        expect(connection.commands, ['START\n', 'STOP\n', 'START\n']);
        expect(find.text('Step 2 of 5'), findsOneWidget);

        connection.receive(
          'LIVE:{"moisture":95,"ph":7.8,"salinity":32,'
          '"nitrogen":1450,"phosphorus":14.5,"potassium":290,'
          '"sample":1,"total":20}\nPROGRESS:1/20\n',
        );
        await _pumpTutorialFrames(tester);
        expect(tutorial.stage, FieldTutorialStage.navigationReadings);
        expect(save, findsNothing);
        connection.receive(
          'RESULT_BEGIN\nMOISTURE:95\nPH:7.8\nSALINITY:32\n'
          'N:1450\nP:14.5\nK:290\nRESULT_END\nTEST_FINISHED\n',
        );
        await _pumpTutorialFrames(tester);
        expect(tutorial.stage, FieldTutorialStage.navigationReview);
        expect(find.text('Step 3 of 5'), findsOneWidget);
        expect(review.hitTestable(), findsOneWidget);
        await tester.tap(review);
        await _pumpTutorialFrames(tester);
        expect(tutorial.stage, FieldTutorialStage.navigationSave);
        expect(find.text('Step 4 of 5'), findsOneWidget);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
        expect(find.text('Rhizophora mucronata'), findsOneWidget);
        await tester.tap(find.text('Next'));
        await _pumpTutorialFrames(tester);
        expect(find.text('Step 5 of 5'), findsOneWidget);
        expect(save.hitTestable(), findsOneWidget);
        await tester.tap(save);
        await _drainOperations(tester);
        await _pumpTime(tester, const Duration(seconds: 3));
        await _pumpTutorialFrames(tester);

        final records = await tester.runAsync(FieldDataStore.loadTests);
        expect(records, hasLength(1));
        expect(records!.single.areaId, area.id);
        expect(records.single.salinity, 32);
        expect(records.single.recommendedSpecies, 'Rhizophora mucronata');
        expect(tutorial.lastSavedTestId, records.single.id);
        expect(tutorial.stage, FieldTutorialStage.openTestSoil);
        expect(find.byType(SoilTestScreen), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _drainOperations(tester);
        tutorial.dispose();
      }
    },
  );

  testBluetooth(
    'assigned simulation saves offline and uploads the original parameters when online',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      platform.enabled = false;
      platform.acceptEnable = false;
      const pointId = '11111111-1111-4111-8111-111111111111';
      const user = UserProfile(
        id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        roleId: 1,
        firstName: 'Field',
        lastName: 'Researcher',
        email: 'field@example.com',
        accountStatus: 'active',
      );
      var online = false;
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.url.path, '/api/mobile/points/$pointId/soil-reading');
          bodies.add(
            Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          );
        }
        if (!online) throw http.ClientException('Offline');
        return http.Response(
          jsonEncode(
            request.method == 'GET'
                ? {'points': []}
                : {
                    'message': 'Soil reading synced.',
                    'reading': {'id': 'reading-id', 'point_id': pointId},
                  },
          ),
          200,
        );
      });
      final sync = SoilSyncService(
        client: client,
        endpoint: Uri.parse('https://example.test/api/mobile'),
        tokenProvider: (_) async => 'server-token',
        observeLifecycle: false,
        retryInterval: const Duration(hours: 1),
      );
      try {
        await _pumpOperation(
          tester,
          Future<void>.sync(() {
            SoilSyncService.shared.start(user);
            return SoilSyncService.shared.syncNow();
          }),
        );
        await _openHardwareTest(
          tester,
          area: const SamplingArea(
            id: pointId,
            pointId: pointId,
            name: 'Website-assigned point',
            latitude: 11.2345,
            longitude: 124.5678,
          ),
        );
        LocationService.shared.position = Position(
          latitude: 11.2345,
          longitude: 124.5678,
          timestamp: DateTime.now(),
          accuracy: 3,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
        await tester.ensureVisible(find.text('Simulate'));
        await tester.tap(find.text('Simulate'));
        await _drainOperations(tester);
        await tester.scrollUntilVisible(find.text('Save simulated test'), 150);
        final save = find.byKey(const ValueKey('soil_save_test'));
        await tester.ensureVisible(save);
        await tester.pump(const Duration(milliseconds: 200));
        expect(save.hitTestable(), findsOneWidget);
        await tester.tap(save);
        await _drainOperations(tester);
        await _pumpTime(tester, const Duration(seconds: 2));

        final records = await tester.runAsync(FieldDataStore.loadTests);
        final pending = records!.single;
        expect(pending.pointId, pointId);
        expect(pending.ownerEmail, user.email);
        expect(pending.syncId, isNotEmpty);
        expect(pending.syncedAt, isNull);

        await _pumpOperation(
          tester,
          Future<void>.sync(() {
            sync.start(user);
            return sync.syncNow();
          }),
        );
        expect(sync.status.pendingCount, 1);
        online = true;
        await _pumpOperation(tester, sync.syncNow());
        expect(sync.status.pendingCount, 0);
        expect(bodies.length, greaterThanOrEqualTo(2));
        for (final body in bodies) {
          expect(body, pending.toMobileJson());
          expect(
            body.keys,
            unorderedEquals([
              'salinity_avg',
              'ph_avg',
              'moisture_avg',
              'nitrogen_avg',
              'phosphorus_avg',
              'potassium_avg',
              'soil_type',
              'species',
              'recorded_at',
              'reading_count',
              'sync_id',
            ]),
          );
          expect(body['salinity_avg'], 32);
          expect(body['ph_avg'], 7.8);
          expect(body['moisture_avg'], 95);
          expect(body['nitrogen_avg'], 1450);
          expect(body['phosphorus_avg'], 14.5);
          expect(body['potassium_avg'], 290);
          expect(body['species'], 'Rhizophora mucronata');
        }
        final saved = (await tester.runAsync(FieldDataStore.loadTests))!.single;
        expect(saved.syncedAt, isNotNull);
        expect(saved.syncId, pending.syncId);
        expect(tester.takeException(), isNull);
      } finally {
        sync.dispose();
        client.close();
        SoilSyncService.shared.stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await _drainOperations(tester);
      }
    },
  );

  testBluetooth(
    'saving a simulated result preserves its readings and save time',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      platform.enabled = false;
      platform.acceptEnable = false;
      await _openHardwareTest(tester);
      await tester.ensureVisible(find.text('Simulate'));
      await tester.tap(find.text('Simulate'));
      await _drainOperations(tester);
      await tester.scrollUntilVisible(find.text('Save simulated test'), 150);
      final beforeSave = DateTime.now();
      await tester.tap(find.text('Save simulated test'));
      await _drainOperations(tester);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('soil_redo_test')),
            )
            .onPressed,
        isNull,
      );
      await _pumpTime(tester, const Duration(seconds: 2));

      final records = await tester.runAsync(FieldDataStore.loadTests);
      final record = records!.single;
      expect(record.pointId, isNull);
      expect(record.recommendedSpecies, 'Rhizophora mucronata');
      expect(record.salinity, 32);
      expect(record.recordedAt.isBefore(beforeSave), isFalse);
      expect(record.recordedAt.isAfter(DateTime.now()), isFalse);
      final savedJson = record.toJson();
      expect(savedJson, isNot(contains('is_simulated')));
      expect(savedJson, isNot(contains('recommendation_is_exact_match')));
      expect(savedJson, isNot(contains('matched_parameter_count')));
      expect(SoilTestRecord.fromJson(savedJson).toJson(), savedJson);
      await tester.pumpWidget(const SizedBox.shrink());
      await _drainOperations(tester);
    },
  );
}

class _UnavailableGeolocator extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => false;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.deniedForever;

  @override
  Stream<ServiceStatus> getServiceStatusStream() => const Stream.empty();
}

Future<void> _openHardwareTest(
  WidgetTester tester, {
  SamplingArea? area,
}) async {
  await _pumpOperation(tester, SoilBleService.shared.stopAutomaticConnection());
  await tester.pumpWidget(
    MaterialApp(
      home: SoilTestScreen(
        area:
            area ??
            const SamplingArea(
              id: 'temporary_hardware_test',
              name: 'Simulation Test',
              latitude: 0,
              longitude: 0,
            ),
        isTemporaryHardwareTest: true,
      ),
    ),
  );
  await _drainOperations(tester);
}

OutlinedButton _actionButton(WidgetTester tester, String label) =>
    tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      ),
    );

Future<void> _pumpOperation(WidgetTester tester, Future<void> operation) async {
  var complete = false;
  Object? error;
  StackTrace? stack;
  unawaited(
    operation.then<void>(
      (_) => complete = true,
      onError: (Object failure, StackTrace trace) {
        error = failure;
        stack = trace;
        complete = true;
      },
    ),
  );
  for (var count = 0; !complete && count < 30; count++) {
    // Stream cancellation can return a future from the root zone. Drain its
    // real microtasks, then pump the widget test's virtual microtasks.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  expect(complete, isTrue, reason: 'Bluetooth operation did not complete.');
  final failure = error;
  if (failure != null) Error.throwWithStackTrace(failure, stack!);
}

Future<void> _drainOperations(WidgetTester tester) async {
  for (var count = 0; count < 4; count++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

Future<void> _pumpTime(WidgetTester tester, Duration duration) async {
  await tester.pump(duration);
  await _drainOperations(tester);
}

Future<void> _pumpTutorialFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _drainOperations(tester);
}

class _FakeBluetoothPlatform extends FlutterClassicBluetoothPlatform {
  bool enabled = true;
  bool acceptEnable = true;
  int enableRequests = 0;
  int discoveryStarts = 0;
  int discoveryStops = 0;
  int pairedDeviceRequests = 0;
  Object? pairedDevicesError;
  Object? discoveryError;
  List<BtcDevice> pairedDevices = [_sensor];
  List<BtcDevice> discoveredDevices = [];
  final List<String> connectAddresses = [];
  final List<_FakeConnection> connections = [];
  Future<bool> Function()? enableOverride;
  Future<List<BtcDevice>> Function()? pairedDevicesOverride;
  Future<BtcConnection> Function(String address)? connectOverride;
  final _adapter = StreamController<BtcAdapterState>.broadcast(sync: true);
  final _discovery = StreamController<BtcDevice>.broadcast(sync: true);

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> enableBluetooth() async {
    enableRequests++;
    final override = enableOverride;
    final accepted = override == null ? acceptEnable : await override();
    if (accepted) enabled = true;
    return accepted;
  }

  @override
  Stream<BtcAdapterState> adapterState() => _adapter.stream;

  @override
  Future<List<BtcDevice>> getPairedDevices() async {
    pairedDeviceRequests++;
    final override = pairedDevicesOverride;
    if (override != null) return await override();
    final error = pairedDevicesError;
    if (error != null) throw error;
    return pairedDevices;
  }

  void setEnabled(bool value) {
    enabled = value;
    _adapter.add(value ? BtcAdapterState.on : BtcAdapterState.off);
  }

  @override
  Future<void> startDiscovery() async {
    discoveryStarts++;
    final error = discoveryError;
    if (error != null) throw error;
    for (final device in discoveredDevices) {
      _discovery.add(device);
    }
  }

  @override
  Future<void> stopDiscovery() async {
    discoveryStops++;
  }

  @override
  Stream<BtcDevice> discoveryResults() => _discovery.stream;

  @override
  Future<bool> bondDevice(String address) async => true;

  @override
  Future<BtcConnection> connect({
    required String address,
    String uuid = BtcUuid.spp,
    bool secure = true,
  }) async {
    connectAddresses.add(address);
    final override = connectOverride;
    return override == null
        ? createConnection(address)
        : await override(address);
  }

  _FakeConnection createConnection(String address) {
    final id = connections.length + 1;
    // BtcConnection registers its native state listener in the constructor.
    // Service tests supply their own state stream, but still allow that setup.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          MethodChannel('flutter_classic_bluetooth/connection_state/$id'),
          (_) async => null,
        );
    final connection = _FakeConnection(id: id, address: address);
    connections.add(connection);
    return connection;
  }

  Future<void> dispose() async {
    for (final connection in connections) {
      connection.dispose();
    }
    await _adapter.close();
    await _discovery.close();
  }
}

class _FakeConnection extends BtcConnection {
  _FakeConnection({required super.id, required super.address})
    : super(methodChannel: const MethodChannel('test/soil_bluetooth'));

  final _input = StreamController<Uint8List>.broadcast(sync: true);
  final _states = StreamController<BtcConnectionState>.broadcast(sync: true);
  final List<String> commands = [];
  late final _RecordingSink _recordingSink = _RecordingSink(id, commands);
  bool _connected = true;
  bool _disposed = false;
  int closeCalls = 0;

  @override
  bool get isConnected => _connected;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<BtcConnectionState> get stateStream => _states.stream;

  @override
  BtcStreamSink get output => _recordingSink;

  void receive(String packet) =>
      _input.add(Uint8List.fromList(utf8.encode(packet)));

  void loseConnection() {
    _connected = false;
    _states.add(BtcConnectionState.disconnected);
  }

  @override
  Future<void> close() async {
    closeCalls++;
    _connected = false;
    if (!_states.isClosed) _states.add(BtcConnectionState.disconnected);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
    unawaited(_input.close());
    unawaited(_states.close());
  }
}

class _RecordingSink extends BtcStreamSink {
  _RecordingSink(int id, this.commands)
    : super(
        connectionId: id,
        methodChannel: const MethodChannel('test/soil_bluetooth'),
      );

  final List<String> commands;

  @override
  Future<void> writeLine(
    String text, {
    String newline = '\r\n',
    Encoding encoding = utf8,
  }) async {
    commands.add('$text$newline');
  }
}
