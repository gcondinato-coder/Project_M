import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/navigation_screen.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/location_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pinSavedMessage =
    'Temporary sampling pin saved. You can now navigate to it.';
const _arrivalMessage = 'You are inside the 15 m sampling area.';
const _notification = ValueKey('app-top-notification');

void main() {
  late GeolocatorPlatform originalGeolocator;
  late _NotificationGeolocator geolocator;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocationService.shared.stopAutomaticTracking();
    originalGeolocator = GeolocatorPlatform.instance;
    geolocator = _NotificationGeolocator();
    GeolocatorPlatform.instance = geolocator;
  });

  tearDown(() async {
    await LocationService.shared.stopAutomaticTracking();
    await geolocator.close();
    GeolocatorPlatform.instance = originalGeolocator;
  });

  testWidgets(
    'assigned coordinates outside Mindanao support selection and an offline map',
    (tester) async {
      const owner = 'field@example.com';
      const firstId = '11111111-1111-4111-8111-111111111111';
      const secondId = '22222222-2222-4222-8222-222222222222';
      SamplingArea area(String id, int rank) => SamplingArea.fromAssignedPoint({
        'id': id,
        'latitude': 11.2345,
        'longitude': 124.5678,
        'priority_rank': rank,
        'project_name': 'Coastal',
        'aoi_name': 'North',
      });
      await FieldDataStore.saveAreas([
        area(firstId, 1),
        area(secondId, 2),
      ], ownerEmail: owner);
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        await tester.pumpWidget(
          const MaterialApp(home: NavigationScreen(ownerEmail: owner)),
        );
        for (var frame = 0; frame < 8; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final dropdown = find.byType(DropdownButtonFormField<String>);
        expect(
          tester.widget<DropdownButtonFormField<String>>(dropdown).initialValue,
          firstId,
        );
        await tester.tap(dropdown);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Coastal / North — Point 2').last);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          tester.widget<DropdownButtonFormField<String>>(dropdown).initialValue,
          secondId,
        );
        final offlineMap = find.byType(SwitchListTile);
        await tester.ensureVisible(offlineMap);
        await tester.tap(offlineMap);
        await tester.pump();
        expect(find.text('Offline navigation map'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('navigation-start-soil-test')),
              )
              .onPressed,
          isNull,
        );
        await tester.runAsync(
          () => FieldDataStore.saveAreas([], ownerEmail: owner),
        );
        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester);
      }
    },
  );

  testWidgets(
    'pin saved and arrival messages appear at the top one at a time',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        await _saveNearbyPin(tester, geolocator);
        expect(find.text(_pinSavedMessage), findsOneWidget);
        expect(find.text(_arrivalMessage), findsNothing);
        expect(find.byKey(_notification), findsOneWidget);
        expect(tester.getTopLeft(find.byKey(_notification)).dy, lessThan(100));
        expect(find.byType(SnackBar), findsNothing);

        for (var fix = 0; fix < 3; fix++) {
          geolocator.emit(_position(7.8, 125.0));
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text(_pinSavedMessage), findsOneWidget);
          expect(find.text(_arrivalMessage), findsNothing);
          expect(find.byKey(_notification), findsOneWidget);
        }

        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(find.text(_pinSavedMessage), findsNothing);
        expect(find.text(_arrivalMessage), findsOneWidget);
        expect(find.byKey(_notification), findsOneWidget);
        expect(tester.getTopLeft(find.byKey(_notification)).dy, lessThan(100));
        expect(find.byType(SnackBar), findsNothing);

        await tester.pump(const Duration(milliseconds: 3200));
        for (var fix = 0; fix < 4; fix++) {
          geolocator.emit(_position(7.8, 125.0));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(_notification), findsNothing);
        expect(await FieldDataStore.loadAreas(), hasLength(1));
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester);
      }
    },
  );

  testWidgets('a queued arrival is skipped if GPS moves outside the area', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      await _saveNearbyPin(tester, geolocator);
      expect(find.text(_pinSavedMessage), findsOneWidget);
      geolocator.emit(_position(7.802, 125.0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3200));
      await tester.pump();
      expect(find.text(_pinSavedMessage), findsNothing);
      expect(find.text(_arrivalMessage), findsNothing);
      expect(find.byKey(_notification), findsNothing);

      geolocator.emit(_position(7.8, 125.0));
      await tester.pump();
      await tester.pump();
      expect(find.text(_arrivalMessage), findsOneWidget);
      expect(find.byKey(_notification), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });
}

Future<void> _saveNearbyPin(
  WidgetTester tester,
  _NotificationGeolocator geolocator,
) async {
  await tester.pumpWidget(const MaterialApp(home: NavigationScreen()));
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final map = find.byKey(const ValueKey('temporary-pin-map'));
  expect(map.hitTestable(), findsOneWidget);
  await tester.tapAt(tester.getCenter(map));
  // FlutterMap distinguishes taps from double taps before delivering onTap.
  // Wait for the native gesture to place the pin before touching Save.
  for (var frame = 0; frame < 4; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final save = find.byKey(const ValueKey('save-temporary-pin'));
  await tester.ensureVisible(save);
  await tester.pump();
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  expect(save.hitTestable(), findsOneWidget);
  await tester.tap(save);
  for (var operation = 0; operation < 12; operation++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (find.text('Saving sampling pin').evaluate().isNotEmpty) break;
    // The serialized preferences writer can await a root-zone future even
    // though the gesture and loading delay use the tester's fake clock.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(find.text('Saving sampling pin'), findsOneWidget);

  // GPS commonly reports a new fix during the loading dialog. It must not
  // race the confirmation message when the newly saved pin is nearby.
  for (var fix = 0; fix < 3; fix++) {
    geolocator.emit(_position(7.8, 125.0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(_arrivalMessage), findsNothing);
  }
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
  expect(find.text('Saving sampling pin'), findsNothing);
}

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 4));
}

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  timestamp: DateTime.now(),
  accuracy: 3,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

class _NotificationGeolocator extends GeolocatorPlatform {
  Position current = _position(7.8, 125.0);
  final _positions = StreamController<Position>.broadcast(sync: true);

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => current;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      _positions.stream;

  @override
  Stream<ServiceStatus> getServiceStatusStream() => const Stream.empty();

  void emit(Position position) {
    current = position;
    _positions.add(position);
  }

  Future<void> close() => _positions.close();
}
