import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/loading_screen.dart';
import 'package:projectm/log_in.dart';
import 'package:projectm/main.dart';
import 'package:projectm/services/device_access_requests.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _settingsChannel = MethodChannel('projectm/location_settings');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeolocatorPlatform originalGeolocator;
  late FlutterClassicBluetoothPlatform originalBluetooth;
  late _FakeGeolocator platform;
  late _FakeBluetooth bluetooth;
  late LocationService service;
  late List<String> events;
  late List<MethodCall> settingsCalls;
  late bool disposed;
  late bool platformClosed;
  late bool acceptEnable;
  late DateTime Function() currentTime;

  setUp(() {
    originalGeolocator = GeolocatorPlatform.instance;
    originalBluetooth = FlutterClassicBluetoothPlatform.instance;
    events = [];
    platform = _FakeGeolocator(events);
    bluetooth = _FakeBluetooth(events);
    GeolocatorPlatform.instance = platform;
    FlutterClassicBluetoothPlatform.instance = bluetooth;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    currentTime = DateTime.now;
    service = LocationService(now: () => currentTime());
    disposed = false;
    platformClosed = false;
    acceptEnable = true;
    settingsCalls = [];
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_settingsChannel, (call) async {
          settingsCalls.add(call);
          events.add(call.method);
          if (acceptEnable) platform.enabled = true;
          return acceptEnable;
        });
  });

  tearDown(() async {
    await service.stopAutomaticTracking();
    if (!disposed) service.dispose();
    await LocationService.shared.stopAutomaticTracking();
    await SoilBleService.shared.stopAutomaticConnection();
    if (!platformClosed) await platform.close();
    GeolocatorPlatform.instance = originalGeolocator;
    FlutterClassicBluetoothPlatform.instance = originalBluetooth;
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_settingsChannel, null);
  });

  test(
    'Android requests permission and enables location before tracking',
    () async {
      platform.enabled = false;
      platform.permission = LocationPermission.denied;

      await service.startAutomaticTracking();

      expect(platform.permissionRequests, 1);
      expect(settingsCalls.map((call) => call.method), [
        'requestEnableLocation',
      ]);
      expect(
        events,
        containsAllInOrder([
          'checkPermission',
          'requestPermission',
          'requestEnableLocation',
          'positionStream',
        ]),
      );
      expect(platform.positionStreams, hasLength(1));
      final settings = platform.settings.single as AndroidSettings;
      expect(settings.accuracy, LocationAccuracy.high);
      expect(settings.distanceFilter, 3);
      expect(settings.forceLocationManager, isTrue);

      final fix = _position(25.03, 121.56);
      platform.positionStreams.single.add(fix);
      expect(service.position, same(fix));
      expect(service.isLoading, isFalse);
    },
  );

  test(
    'an enabled service with permission starts one shared GPS stream',
    () async {
      await Future.wait([
        service.startAutomaticTracking(),
        service.startAutomaticTracking(),
      ]);
      await _drainMicrotasks();

      expect(platform.permissionRequests, 0);
      expect(settingsCalls, isEmpty);
      expect(platform.positionStreams, hasLength(1));

      final fix = _position(25.04, 121.57);
      platform.positionStreams.single.add(fix);
      await service.startAutomaticTracking();
      expect(service.position, same(fix));
      expect(platform.positionStreams, hasLength(1));
    },
  );

  test(
    'disabled location on iOS finishes without an Android enable dialog',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      platform.enabled = false;
      platform.permission = LocationPermission.denied;

      await service.startAutomaticTracking();

      expect(service.isLoading, isFalse);
      expect(service.status, contains('disabled'));
      expect(platform.permissionRequests, 0);
      expect(settingsCalls, isEmpty);
      expect(platform.positionStreams, isEmpty);
    },
  );

  test(
    'a denied request waits for a genuine reopen before asking again',
    () async {
      platform.permission = LocationPermission.denied;
      platform.requestResult = LocationPermission.denied;
      await service.startAutomaticTracking();

      service.pauseAutomaticTracking();
      await service.resumeAutomaticTracking(retryRequests: false);
      await service.startAutomaticTracking();
      expect(platform.permissionRequests, 1);
      expect(platform.positionStreams, isEmpty);

      service.pauseAutomaticTracking();
      platform.requestResult = LocationPermission.whileInUse;
      await service.resumeAutomaticTracking(retryRequests: true);

      expect(platform.permissionRequests, 2);
      expect(platform.positionStreams, hasLength(1));
    },
  );

  test(
    'permanently denied permission never opens a permission dialog',
    () async {
      platform.permission = LocationPermission.deniedForever;

      await service.startAutomaticTracking();
      service.pauseAutomaticTracking();
      await service.resumeAutomaticTracking();

      expect(platform.permissionRequests, 0);
      expect(settingsCalls, isEmpty);
      expect(platform.positionStreams, isEmpty);
      expect(service.status, contains('app settings'));
      expect(service.isLoading, isFalse);
    },
  );

  test('declining location enable retries only on a genuine reopen', () async {
    platform.enabled = false;
    acceptEnable = false;
    await service.startAutomaticTracking();

    service.pauseAutomaticTracking();
    await service.resumeAutomaticTracking(retryRequests: false);
    expect(settingsCalls, hasLength(1));
    expect(platform.positionStreams, isEmpty);

    service.pauseAutomaticTracking();
    acceptEnable = true;
    await service.resumeAutomaticTracking();
    expect(settingsCalls, hasLength(2));
    expect(platform.positionStreams, hasLength(1));
  });

  test('pausing cancels GPS and resuming starts a fresh stream', () async {
    await service.startAutomaticTracking();
    final firstStream = platform.positionStreams.single;
    firstStream.add(_position(25.03, 121.56));

    service.pauseAutomaticTracking();
    await _drainMicrotasks();
    expect(firstStream.hasListener, isFalse);
    expect(service.position, isNull);
    firstStream.add(_position(0, 0));
    expect(service.position, isNull);

    await service.resumeAutomaticTracking(retryRequests: false);
    final currentFix = _position(25.05, 121.58);
    platform.positionStreams.last.add(currentFix);
    expect(platform.positionStreams, hasLength(2));
    expect(service.position, same(currentFix));
    expect(platform.permissionRequests, 0);
    await firstStream.close();
  });

  test('turning location off requests enable and restarts GPS', () async {
    await service.startAutomaticTracking();
    final firstStream = platform.positionStreams.single;

    platform.setEnabled(false);
    await _drainMicrotasks();

    expect(settingsCalls, hasLength(1));
    expect(firstStream.hasListener, isFalse);
    expect(platform.positionStreams, hasLength(2));
    final fix = _position(25.05, 121.58);
    platform.positionStreams.last.add(fix);
    expect(service.position, same(fix));
    await firstStream.close();
  });

  test(
    'manually enabling location resumes after a declined enable dialog',
    () async {
      platform.enabled = false;
      acceptEnable = false;
      await service.startAutomaticTracking();

      platform.setEnabled(true);
      await _drainMicrotasks();

      expect(settingsCalls, hasLength(1));
      expect(platform.positionStreams, hasLength(1));
    },
  );

  test(
    'a disabled GPS error and status event open one enable dialog',
    () async {
      await service.startAutomaticTracking();
      final firstStream = platform.positionStreams.single;

      platform.enabled = false;
      firstStream.addError(const LocationServiceDisabledException());
      platform.statusEvents.add(ServiceStatus.disabled);
      await _drainMicrotasks();

      expect(settingsCalls, hasLength(1));
      expect(firstStream.hasListener, isFalse);
      expect(platform.positionStreams, hasLength(2));
      final fix = _position(25.05, 121.58);
      platform.positionStreams.last.add(fix);
      expect(service.position, same(fix));
      await firstStream.close();
    },
  );

  test('a stale cached fix waits for a live GPS fix', () async {
    final now = DateTime.utc(2026, 10, 5, 12);
    currentTime = () => now;
    final staleFix = _position(
      25.03,
      121.56,
      timestamp: now.subtract(const Duration(minutes: 2)),
    );
    platform.lastKnownOverride = () async => staleFix;

    await service.startAutomaticTracking();
    await _drainMicrotasks();

    expect(service.position, isNull);
    expect(service.isLoading, isTrue);
    expect(service.status, contains('satellite lock'));
    expect(platform.positionStreams.single.hasListener, isTrue);

    final liveFix = _position(25.05, 121.58, timestamp: now);
    platform.positionStreams.single.add(liveFix);
    expect(service.position, same(liveFix));
    expect(service.isLoading, isFalse);
  });

  test('a cached fix with a future timestamp waits for live GPS', () async {
    final now = DateTime.utc(2026, 10, 5, 12);
    currentTime = () => now;
    platform.lastKnownOverride = () async => _position(
      25.03,
      121.56,
      timestamp: now.add(const Duration(minutes: 1)),
    );

    await service.startAutomaticTracking();
    await _drainMicrotasks();

    expect(service.position, isNull);
    expect(service.isLoading, isTrue);
    final liveFix = _position(25.05, 121.58, timestamp: now);
    platform.positionStreams.single.add(liveFix);
    expect(service.position, same(liveFix));
  });

  test('a fresh cached fix is replaced when live GPS arrives', () async {
    final now = DateTime.utc(2026, 10, 5, 12);
    currentTime = () => now;
    final cachedFix = _position(
      25.03,
      121.56,
      timestamp: now.subtract(const Duration(seconds: 30)),
    );
    platform.lastKnownOverride = () async => cachedFix;

    await service.startAutomaticTracking();
    await _drainMicrotasks();

    expect(service.position, same(cachedFix));
    expect(service.status, contains('recent location'));
    expect(service.isLoading, isFalse);
    final liveFix = _position(25.05, 121.58, timestamp: now);
    platform.positionStreams.single.add(liveFix);
    expect(service.position, same(liveFix));
  });

  test('a late cached fix cannot replace the latest live GPS fix', () async {
    final pendingCachedFix = Completer<Position?>();
    platform.lastKnownOverride = () => pendingCachedFix.future;
    await service.startAutomaticTracking();

    final liveFix = _position(25.03, 121.56);
    platform.positionStreams.single.add(liveFix);
    pendingCachedFix.complete(_position(24.9, 121.5));
    await _drainMicrotasks();

    expect(service.position, same(liveFix));
  });

  test('stopping during a permission request ignores its late grant', () async {
    platform.permission = LocationPermission.denied;
    final pendingPermission = Completer<LocationPermission>();
    platform.permissionOverride = () => pendingPermission.future;
    final attempt = service.startAutomaticTracking();
    await _drainMicrotasks();
    expect(platform.permissionRequests, 1);

    await service.stopAutomaticTracking();
    pendingPermission.complete(LocationPermission.whileInUse);
    await attempt;
    platform.setEnabled(true);
    await _drainMicrotasks();

    expect(platform.positionStreams, isEmpty);
    expect(platform.statusEvents.hasListener, isFalse);
    expect(settingsCalls, isEmpty);
    expect(service.position, isNull);
  });

  test(
    'disposing ignores a late cached position and cancels listeners',
    () async {
      final pendingCachedFix = Completer<Position?>();
      platform.lastKnownOverride = () => pendingCachedFix.future;
      await service.startAutomaticTracking();

      service.dispose();
      disposed = true;
      pendingCachedFix.complete(_position(25.03, 121.56));
      await _drainMicrotasks();
      await service.startAutomaticTracking();

      expect(service.position, isNull);
      expect(platform.statusEvents.hasListener, isFalse);
      expect(platform.positionStreams.single.hasListener, isFalse);
      expect(platform.positionStreams, hasLength(1));
    },
  );

  test('location and Bluetooth permission dialogs run in sequence', () async {
    platform.permission = LocationPermission.denied;
    final pendingPermission = Completer<LocationPermission>();
    platform.permissionOverride = () => pendingPermission.future;
    bluetooth.supported = true;
    final bleService = SoilBleService();
    try {
      final locationAttempt = service.startAutomaticTracking();
      await _drainMicrotasks();
      final bluetoothAttempt = bleService.startAutomaticConnection();
      await _drainMicrotasks();

      expect(DeviceAccessRequests.isPending, isTrue);
      expect(platform.permissionRequests, 1);
      expect(bluetooth.enableRequests, 0);

      pendingPermission.complete(LocationPermission.whileInUse);
      await Future.wait([locationAttempt, bluetoothAttempt]);

      expect(bluetooth.enableRequests, 1);
      expect(
        events.indexOf('bluetoothEnable'),
        greaterThan(events.indexOf('permissionCompleted')),
      );
      expect(DeviceAccessRequests.isPending, isFalse);
    } finally {
      await bleService.dispose();
    }
  });

  void testStartup(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        // The startup screen's delayed transition must finish after unmounting.
        await tester.pump(const Duration(seconds: 6));
        await _pumpOperation(
          tester,
          LocationService.shared.stopAutomaticTracking(),
        );
        await _pumpOperation(
          tester,
          SoilBleService.shared.stopAutomaticConnection(),
        );
        await _pumpOperation(tester, platform.close());
        platformClosed = true;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testStartup('opening MyApp requests GPS before login and starts Bluetooth', (
    tester,
  ) async {
    platform.enabled = false;
    platform.permission = LocationPermission.denied;

    await tester.pumpWidget(const MyApp());
    await _drainWidgetOperations(tester);

    expect(find.byType(AppStartupScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(platform.permissionRequests, 1);
    expect(settingsCalls, hasLength(1));
    expect(platform.positionStreams, hasLength(1));
    expect(bluetooth.supportChecks, 1);
  });

  testStartup('denied location still allows Bluetooth startup', (tester) async {
    platform.permission = LocationPermission.denied;
    platform.requestResult = LocationPermission.denied;

    await tester.pumpWidget(const MyApp());
    await _drainWidgetOperations(tester);

    expect(platform.permissionRequests, 1);
    expect(platform.positionStreams, isEmpty);
    expect(bluetooth.supportChecks, 1);
    expect(find.byType(AppStartupScreen), findsOneWidget);
  });

  testStartup('MyApp ignores dialog resume but retries on a genuine reopen', (
    tester,
  ) async {
    platform.permission = LocationPermission.denied;
    final pendingPermission = Completer<LocationPermission>();
    platform.permissionOverride = () => pendingPermission.future;
    await tester.pumpWidget(const MyApp());
    await _drainWidgetOperations(tester);
    expect(platform.permissionRequests, 1);
    expect(DeviceAccessRequests.isPending, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    pendingPermission.complete(LocationPermission.denied);
    await _drainWidgetOperations(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _drainWidgetOperations(tester);
    expect(platform.permissionRequests, 1);
    expect(bluetooth.supportChecks, greaterThanOrEqualTo(1));

    platform.permissionOverride = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _drainWidgetOperations(tester);
    expect(platform.permissionRequests, 2);
    expect(platform.positionStreams, hasLength(1));
  });

  testStartup('backgrounding during startup permission waits for resume', (
    tester,
  ) async {
    platform.permission = LocationPermission.denied;
    final pendingPermission = Completer<LocationPermission>();
    platform.permissionOverride = () => pendingPermission.future;
    await tester.pumpWidget(const MyApp());
    await _drainWidgetOperations(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    pendingPermission.complete(LocationPermission.whileInUse);
    await _drainWidgetOperations(tester);
    expect(platform.positionStreams, isEmpty);
    expect(bluetooth.supportChecks, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _drainWidgetOperations(tester);
    expect(platform.permissionRequests, 1);
    expect(platform.positionStreams, hasLength(1));
    expect(bluetooth.supportChecks, 1);
  });
}

Future<void> _drainMicrotasks() => Future<void>.delayed(Duration.zero);

Future<void> _drainWidgetOperations(WidgetTester tester) async {
  for (var count = 0; count < 4; count++) {
    await tester.runAsync(_drainMicrotasks);
    await tester.pump();
  }
}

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
    await tester.runAsync(_drainMicrotasks);
    await tester.pump();
  }
  expect(complete, isTrue, reason: 'Device access operation did not complete.');
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}

Position _position(double latitude, double longitude, {DateTime? timestamp}) =>
    Position(
      latitude: latitude,
      longitude: longitude,
      timestamp: timestamp ?? DateTime.now(),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

class _FakeGeolocator extends GeolocatorPlatform {
  _FakeGeolocator(this.events);

  final List<String> events;
  bool enabled = true;
  LocationPermission permission = LocationPermission.whileInUse;
  LocationPermission requestResult = LocationPermission.whileInUse;
  int permissionRequests = 0;
  Future<LocationPermission> Function()? permissionOverride;
  Future<Position?> Function()? lastKnownOverride;
  final statusEvents = StreamController<ServiceStatus>.broadcast(sync: true);
  final positionStreams = <StreamController<Position>>[];
  final settings = <LocationSettings?>[];

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<LocationPermission> checkPermission() async {
    events.add('checkPermission');
    return permission;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    permissionRequests++;
    events.add('requestPermission');
    final override = permissionOverride;
    final result = override == null ? requestResult : await override();
    permission = result;
    events.add('permissionCompleted');
    return result;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async {
    return await lastKnownOverride?.call();
  }

  @override
  Stream<ServiceStatus> getServiceStatusStream() => statusEvents.stream;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    events.add('positionStream');
    settings.add(locationSettings);
    final controller = StreamController<Position>.broadcast(sync: true);
    positionStreams.add(controller);
    return controller.stream;
  }

  void setEnabled(bool value) {
    enabled = value;
    statusEvents.add(value ? ServiceStatus.enabled : ServiceStatus.disabled);
  }

  Future<void> close() async {
    await statusEvents.close();
    for (final controller in positionStreams) {
      await controller.close();
    }
  }
}

class _FakeBluetooth extends FlutterClassicBluetoothPlatform {
  _FakeBluetooth(this.events);

  final List<String> events;
  bool supported = false;
  int supportChecks = 0;
  int enableRequests = 0;

  @override
  Future<bool> isSupported() async {
    supportChecks++;
    return supported;
  }

  @override
  Future<bool> isEnabled() async => false;

  @override
  Stream<BtcAdapterState> adapterState() => const Stream.empty();

  @override
  Future<bool> enableBluetooth() async {
    events.add('bluetoothEnable');
    enableRequests++;
    return false;
  }
}
