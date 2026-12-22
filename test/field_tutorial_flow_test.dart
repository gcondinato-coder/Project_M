import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/home_screen.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/navigation_screen.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/field_tutorial_controller.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:projectm/services/tutorial_progress.dart';
import 'package:projectm/soil_test_screen.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _user = UserProfile(
  id: 43,
  roleId: 1,
  firstName: 'Tutorial',
  lastName: 'Tester',
  email: 'tutorial@example.com',
  accountStatus: 'active',
);

const _assignedArea = SamplingArea(
  id: 'assigned-area',
  name: 'Existing website assignment',
  latitude: 7.8,
  longitude: 125.0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeolocatorPlatform originalGeolocator;
  late _TutorialGeolocator geolocator;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocationService.shared.stopAutomaticTracking();
    await SoilBleService.shared.stopAutomaticConnection();
    originalGeolocator = GeolocatorPlatform.instance;
    geolocator = _TutorialGeolocator();
    GeolocatorPlatform.instance = geolocator;
  });

  tearDown(() async {
    await LocationService.shared.stopAutomaticTracking();
    await SoilBleService.shared.stopAutomaticConnection();
    await geolocator.close();
    GeolocatorPlatform.instance = originalGeolocator;
  });

  testWidgets(
    'Previous Tests links an existing reading only after a point is chosen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const point = SamplingArea(
        id: '11111111-1111-4111-8111-111111111111',
        pointId: '11111111-1111-4111-8111-111111111111',
        name: 'Original assigned point',
        latitude: 7.8,
        longitude: 125,
      );
      await TutorialProgress.markSeen(_user);
      await FieldDataStore.saveAreas([point], ownerEmail: _user.email);
      await FieldDataStore.saveTest(
        SoilTestRecord(
          id: 'saved-simulation',
          areaId: point.id,
          areaName: point.name,
          recordedAt: DateTime.utc(2026, 1, 1),
          salinity: 32,
          ph: 7.8,
          soilType: 'Clay loam',
          moisture: 95,
          nitrogen: 1450,
          phosphorus: 14.5,
          potassium: 290,
          recommendedSpecies: 'Rhizophora mucronata',
        ),
        ownerEmail: _user.email,
      );
      final original = (await FieldDataStore.loadTests()).single;
      try {
        await tester.pumpWidget(
          const MaterialApp(home: HomeScreen(user: _user)),
        );
        await _pumpFrames(tester);
        await _tap(tester, find.text('Previous Tests'));
        await _tap(
          tester,
          find.byKey(const ValueKey('link_reading_saved-simulation')),
        );
        final confirm = find.widgetWithText(FilledButton, 'Link and sync');
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        expect((await FieldDataStore.loadTests()).single.pointId, isNull);
        await _tap(tester, find.text('Cancel'));
        expect((await FieldDataStore.loadTests()).single.pointId, isNull);
        await _tap(
          tester,
          find.byKey(const ValueKey('link_reading_saved-simulation')),
        );
        await _tap(tester, find.text(point.name).last);
        await _tap(tester, confirm);
        await _pumpFrames(tester);
        expect((await FieldDataStore.loadTests()).single.toJson(), {
          ...original.toJson(),
          'point_id': point.pointId,
        });
        expect(find.text('Waiting to sync'), findsOneWidget);
        expect(find.text('Link to website point'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester);
      }
    },
  );

  for (final viewport in [const Size(800, 1200), const Size(390, 844)]) {
    testWidgets(
      'the Home tutorial completes both tests and reviews the saved result at ${viewport.width.round()} pixels',
      (tester) async {
        await tester.binding.setSurfaceSize(viewport);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        try {
          final tutorial = await _openTutorialNavigation(tester);
          expect(tutorial.stage, FieldTutorialStage.pinLocation);
          expect(
            find.textContaining('This is for testing only.'),
            findsOneWidget,
          );
          expect(
            find.text(
              'Suggestion: choose a location near you so you are within 15 meters of the pin. You cannot start a soil test outside the 15-meter area.',
            ),
            findsOneWidget,
          );

          await _placeAndSavePin(tester, tutorial);
          expect(tutorial.practiceArea, isNotNull);
          expect(tutorial.stage, FieldTutorialStage.startNavigationTest);

          await _tapPresentedTarget(
            tester,
            find.byKey(const ValueKey('navigation-start-soil-test')),
          );
          expect(find.byType(SoilTestScreen), findsOneWidget);
          expect(tutorial.stage, FieldTutorialStage.navigationReadings);
          await _completePracticeTest(tester, tutorial, firstTest: true);

          expect(find.byType(HomeScreen), findsOneWidget);
          expect(find.byType(NavigationScreen), findsNothing);
          expect(find.text('Tap Test Soil to continue.'), findsOneWidget);
          expect(tutorial.stage, FieldTutorialStage.openTestSoil);
          expect(await FieldDataStore.loadTests(), hasLength(1));

          // Tap the highlighted dashboard feature, just as the user does.
          await _tapTourTarget(tester);
          expect(find.byType(SoilTestScreen), findsOneWidget);
          expect(tutorial.stage, FieldTutorialStage.soilReadings);
          await _completePracticeTest(tester, tutorial, firstTest: false);

          expect(find.text('Tap Previous Tests to continue.'), findsOneWidget);
          expect(tutorial.stage, FieldTutorialStage.openPreviousTests);
          final records = await FieldDataStore.loadTests();
          expect(records, hasLength(2));
          expect(records.every((record) => record.salinity == 32), isTrue);
          expect(
            records.every(
              (record) => record.areaId == tutorial.practiceArea!.id,
            ),
            isTrue,
          );
          expect(records.first.recommendedSpecies, isNotEmpty);

          await _tapTourTarget(tester);
          final savedTest = find.byKey(const ValueKey('tutorial_saved_test'));
          expect(savedTest, findsOneWidget);
          expect(find.text('Step 1 of 1'), findsOneWidget);
          await _tapPresentedTarget(tester, savedTest);
          expect(tutorial.stage, FieldTutorialStage.reviewSavedTest);
          expect(find.text('Review your practice result'), findsOneWidget);
          expect(find.text('Step 1 of 2'), findsOneWidget);
          final finish = find.byKey(const ValueKey('tutorial_finish'));
          expect(tester.widget<FilledButton>(finish).onPressed, isNull);
          await _tapPresentedTarget(tester, find.text('Next'));
          expect(find.text('Step 2 of 2'), findsOneWidget);
          await _tapPresentedTarget(tester, finish);

          expect(tutorial.stage, FieldTutorialStage.complete);
          expect(tutorial.isActive, isFalse);
          expect(find.byType(GuidedTourOverlay), findsNothing);
          expect(find.text('Finish tutorial'), findsNothing);
          expect(find.byType(HomeScreen), findsOneWidget);
          await _completeNormalSoilTest(tester, expectedTestCount: 3);
          expect(tutorial.stage, FieldTutorialStage.complete);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester);
        }
      },
    );
  }

  for (final entry in ['returning visit', 'skip on Home', 'skip in Navigate']) {
    testWidgets('Test Soil opens and saves normally after $entry', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        if (entry == 'returning visit') {
          await TutorialProgress.markSeen(_user);
          geolocator.current = null;
          await tester.pumpWidget(
            const MaterialApp(home: HomeScreen(user: _user)),
          );
          await _pumpFrames(tester);
        } else if (entry == 'skip on Home') {
          geolocator.current = null;
          await tester.pumpWidget(
            const MaterialApp(home: HomeScreen(user: _user)),
          );
          await _pumpFrames(tester);
          await _tapPresentedTarget(tester, find.text('Skip tour'));
        } else {
          final tutorial = await _openTutorialNavigation(tester);
          await _tapPresentedTarget(tester, find.text('Skip tour'));
          expect(tutorial.isActive, isFalse);
          await tester.pageBack();
          await _pumpFrames(tester);
        }

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byType(GuidedTourOverlay), findsNothing);
        await _completeNormalSoilTest(tester, expectedTestCount: 1);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester);
      }
    });
  }

  testWidgets('a practice pin is still required when assigned areas exist', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await FieldDataStore.saveAreas([_assignedArea]);
    try {
      final tutorial = await _openTutorialNavigation(tester);
      expect(find.byKey(const ValueKey('temporary-pin-map')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('navigation-start-soil-test')),
        findsNothing,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('save-temporary-pin')),
            )
            .onPressed,
        isNull,
      );
      expect(tutorial.stage, FieldTutorialStage.pinLocation);

      await _placeAndSavePin(tester, tutorial);
      final areas = await FieldDataStore.loadAreas();
      expect(areas, hasLength(2));
      expect(areas.first.toJson(), _assignedArea.toJson());
      expect(tutorial.practiceArea!.id, isNot(_assignedArea.id));
      expect(tutorial.stage, FieldTutorialStage.startNavigationTest);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('navigation-start-soil-test')),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });

  testWidgets('skipping preserves a draft pin when assigned areas exist', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await FieldDataStore.saveAreas([_assignedArea]);
    try {
      final tutorial = await _openTutorialNavigation(tester);
      await _placePin(tester, tutorial);
      await _tapPresentedTarget(tester, find.text('Skip tour'));

      expect(tutorial.isActive, isFalse);
      expect(find.byType(GuidedTourOverlay), findsNothing);
      expect(find.byKey(const ValueKey('temporary-pin-map')), findsOneWidget);
      expect(find.textContaining('Pin: 7.800000, 125.000000'), findsOneWidget);
      final save = find.byKey(const ValueKey('save-temporary-pin'));
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await _tapPresentedTarget(tester, save);
      await tester.pump(const Duration(seconds: 3));
      await _pumpFrames(tester);

      final areas = await FieldDataStore.loadAreas();
      expect(areas, hasLength(2));
      expect(areas.first.toJson(), _assignedArea.toJson());
      final savedPin = areas.last;
      expect(savedPin.id, startsWith('temporary_'));
      expect(savedPin.latitude, closeTo(7.8, 0.000001));
      expect(savedPin.longitude, closeTo(125.0, 0.000001));
      expect(find.byKey(const ValueKey('temporary-pin-map')), findsNothing);
      final start = find.byKey(const ValueKey('navigation-start-soil-test'));
      await _reveal(tester, start);
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
      await _tapPresentedTarget(tester, start);
      expect(find.byType(SoilTestScreen), findsOneWidget);
      expect(
        tester.widget<SoilTestScreen>(find.byType(SoilTestScreen)).area.id,
        savedPin.id,
      );
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });

  testWidgets('GPS outside the 15-meter pin area cannot start a test', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      final tutorial = await _openTutorialNavigation(tester);
      await _placeAndSavePin(tester, tutorial);
      final start = find.byKey(const ValueKey('navigation-start-soil-test'));
      final previouslyEnabledStart = tester
          .widget<FilledButton>(start)
          .onPressed!;

      // Move over 100 meters from the saved point after the button was enabled.
      // Its old callback must check the current GPS fix as well as its UI state.
      geolocator.emit(_position(7.801, 125.0));
      await _pumpFrames(tester);
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      previouslyEnabledStart();
      await _pumpFrames(tester);
      expect(find.byType(SoilTestScreen), findsNothing);
      expect(tutorial.stage, FieldTutorialStage.startNavigationTest);
      expect(
        find.text('Move inside the 15-meter area before starting a soil test.'),
        findsOneWidget,
      );
      expect(await FieldDataStore.loadTests(), isEmpty);

      geolocator.emit(_position(7.8, 125.0));
      await _pumpFrames(tester);
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
      await _tapPresentedTarget(tester, start);
      expect(find.byType(SoilTestScreen), findsOneWidget);
      expect(tutorial.stage, FieldTutorialStage.navigationReadings);
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });

  testWidgets('missing GPS can be refreshed from the highlighted map', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    geolocator.current = null;
    try {
      final tutorial = await _openTutorialNavigation(tester);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      final map = find.byKey(const ValueKey('temporary-pin-map'));
      await tester.tapAt(tester.getCenter(map));
      await _pumpFrames(tester);
      expect(tutorial.stage, FieldTutorialStage.pinLocation);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('save-temporary-pin')),
            )
            .onPressed,
        isNull,
      );

      geolocator.current = _position(7.8, 125.0);
      await _tapPresentedTarget(tester, find.text('Refresh GPS'));
      // Stream cancellation returns a root-zone Future in the Dart SDK. Flush
      // that work as well as fake frame time after the native refresh tap.
      for (var operation = 0; operation < 4; operation++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await _pumpFrames(tester);
      expect(
        LocationService.shared.position,
        isNotNull,
        reason:
            'Refresh GPS must acquire the newly available position. '
            'Status: ${LocationService.shared.status}; '
            'last-known requests: ${geolocator.lastKnownRequests}; '
            'position streams: ${geolocator.positionStreamRequests}.',
      );
      expect(
        tester.widget<FlutterMap>(map).options.onTap,
        isNotNull,
        reason: 'The native map must allow placing a pin after GPS recovers.',
      );
      expect(find.text('Refresh GPS'), findsNothing);
      await _placeAndSavePin(tester, tutorial, explainArrival: false);
      final start = find.byKey(const ValueKey('navigation-start-soil-test'));
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      expect(find.text('Check the 15-meter area'), findsOneWidget);
      await _tapPresentedTarget(tester, find.text('Next'));
      expect(find.text('Step 4 of 4'), findsOneWidget);
      await _tapPresentedTarget(tester, start);
      expect(find.byType(SoilTestScreen), findsOneWidget);
      expect(tutorial.stage, FieldTutorialStage.navigationReadings);
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });

  testWidgets('missing GPS can be refreshed inside the framed Soil tutorial', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    try {
      final tutorial = await _openTutorialNavigation(tester);
      await _placeAndSavePin(tester, tutorial);
      await _tapPresentedTarget(
        tester,
        find.byKey(const ValueKey('navigation-start-soil-test')),
      );
      expect(find.byType(SoilTestScreen), findsOneWidget);
      expect(find.text('Step 1 of 5'), findsOneWidget);

      await tester.runAsync(LocationService.shared.stopAutomaticTracking);
      await _pumpFrames(tester);
      expect(LocationService.shared.position, isNull);
      final refresh = find.byKey(const ValueKey('soil_tutorial_refresh_gps'));
      expect(refresh.hitTestable(), findsOneWidget);
      geolocator.current = _position(
        tutorial.practiceArea!.latitude,
        tutorial.practiceArea!.longitude,
      );
      await tester.tap(refresh);
      for (var operation = 0; operation < 4; operation++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await _pumpFrames(tester);
      expect(LocationService.shared.position, isNotNull);
      expect(refresh, findsNothing);
      expect(
        find.byKey(const ValueKey('soil_simulate_test')).hitTestable(),
        findsOneWidget,
      );
      await _completePracticeTest(tester, tutorial, firstTest: true);
      expect(tutorial.stage, FieldTutorialStage.openTestSoil);
      expect(await FieldDataStore.loadTests(), hasLength(1));
      expect(tester.takeException(), isNull);
    } finally {
      await _disposeApp(tester);
    }
  });

  for (var step = 0; step < 4; step++) {
    testWidgets('Skip tour restores normal navigation from step ${step + 1}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      try {
        final tutorial = await _openTutorialNavigation(tester);
        if (step == 1) {
          await _placePin(tester, tutorial);
        } else if (step >= 2) {
          await _placeAndSavePin(tester, tutorial, explainArrival: step == 3);
        }
        expect(find.text('Step ${step + 1} of 4'), findsOneWidget);
        await _tapPresentedTarget(tester, find.text('Skip tour'));
        expect(tutorial.isActive, isFalse);
        expect(find.byType(GuidedTourOverlay), findsNothing);
        expect(find.byType(NavigationScreen), findsOneWidget);
        if (step < 2) {
          final map = find.byKey(const ValueKey('temporary-pin-map'));
          if (step == 0) {
            await tester.tapAt(tester.getCenter(map));
            await _pumpFrames(tester);
          } else {
            // Skipping after placing a pin must preserve the user's draft.
            expect(
              find.textContaining('Pin: 7.800000, 125.000000'),
              findsOneWidget,
            );
          }
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('save-temporary-pin')),
                )
                .onPressed,
            isNotNull,
          );
        } else {
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const ValueKey('navigation-start-soil-test')),
                )
                .onPressed,
            isNotNull,
          );
        }
        expect(await FieldDataStore.loadTests(), isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeApp(tester);
      }
    });
  }
}

Future<FieldTutorialController> _openTutorialNavigation(
  WidgetTester tester,
) async {
  await tester.pumpWidget(const MaterialApp(home: HomeScreen(user: _user)));
  await _pumpFrames(tester);
  expect(find.text('Step 1 of 6'), findsOneWidget);
  for (var introduction = 0; introduction < 3; introduction++) {
    await _tap(tester, find.text('Next'));
  }
  expect(find.text('Tap Navigate to continue.'), findsOneWidget);
  expect(find.text('Next'), findsNothing);
  await _tapTourTarget(tester);
  expect(find.byType(NavigationScreen), findsOneWidget);
  return tester
      .widget<NavigationScreen>(find.byType(NavigationScreen))
      .tutorial!;
}

Future<void> _tapTourTarget(WidgetTester tester) async {
  final target = find.byKey(const ValueKey('guided-tour-target-action'));
  expect(target, findsOneWidget);
  await tester.tapAt(tester.getCenter(target));
  await _pumpFrames(tester);
}

Future<void> _placeAndSavePin(
  WidgetTester tester,
  FieldTutorialController tutorial, {
  bool explainArrival = true,
}) async {
  await _placePin(tester, tutorial);
  await _tapPresentedTarget(
    tester,
    find.byKey(const ValueKey('save-temporary-pin')),
  );
  await tester.pump(const Duration(seconds: 3));
  await _pumpFrames(tester);
  expect(tutorial.stage, FieldTutorialStage.startNavigationTest);
  expect(find.text('Step 3 of 4'), findsOneWidget);
  expect(find.text('Check the 15-meter area'), findsOneWidget);
  if (explainArrival) {
    await _tapPresentedTarget(tester, find.text('Next'));
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(find.text('Complete your first soil test'), findsOneWidget);
  }
}

Future<void> _placePin(
  WidgetTester tester,
  FieldTutorialController tutorial,
) async {
  final map = find.byKey(const ValueKey('temporary-pin-map'));
  expect(find.text('Step 1 of 4'), findsOneWidget);
  expect(find.text('Next'), findsNothing);
  await tester.tapAt(tester.getCenter(map));
  await _pumpFrames(tester);
  expect(tutorial.stage, FieldTutorialStage.savePin);
  expect(find.text('Step 2 of 4'), findsOneWidget);
  expect(find.text('Next'), findsNothing);
}

Future<void> _tapPresentedTarget(WidgetTester tester, Finder finder) async {
  // The coachmark reveals its own target. Tap it through the overlay without
  // moving the background or invoking its callback directly.
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _pumpFrames(tester);
}

Future<void> _completeNormalSoilTest(
  WidgetTester tester, {
  required int expectedTestCount,
}) async {
  await _tap(tester, find.text('Test Soil'));
  expect(find.byType(SoilTestScreen), findsOneWidget);
  final screen = tester.widget<SoilTestScreen>(find.byType(SoilTestScreen));
  expect(screen.tutorial, isNull);
  expect(screen.isTemporaryHardwareTest, isTrue);
  expect(find.byType(GuidedTourOverlay), findsNothing);
  expect(
    find.byKey(const ValueKey('tutorial_review_recommendation')),
    findsNothing,
  );

  await _tap(tester, find.byKey(const ValueKey('soil_simulate_test')));
  final save = find.byKey(const ValueKey('soil_save_test'));
  await _reveal(tester, save);
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  await _tap(tester, save);
  await tester.pump(const Duration(seconds: 3));
  await _pumpFrames(tester);

  expect(find.byType(SoilTestScreen), findsNothing);
  expect(find.byType(HomeScreen), findsOneWidget);
  expect(find.byType(GuidedTourOverlay), findsNothing);
  final records = await FieldDataStore.loadTests();
  expect(records, hasLength(expectedTestCount));
  expect(records.first.areaId, 'temporary_hardware_test');
  expect(records.first.salinity, 32);
}

Future<void> _completePracticeTest(
  WidgetTester tester,
  FieldTutorialController tutorial, {
  required bool firstTest,
}) async {
  final save = find.byKey(const ValueKey('soil_save_test'));
  expect(save, findsNothing);
  expect(find.byType(GuidedTourOverlay), findsOneWidget);
  expect(find.text('Step 1 of 5'), findsOneWidget);
  final simulate = find.byKey(const ValueKey('soil_simulate_test'));
  expect(simulate.hitTestable(), findsOneWidget);
  await tester.tap(simulate);
  await tester.pump();
  expect(save, findsNothing);
  expect(find.text('Step 2 of 5'), findsOneWidget);
  expect(find.text('Next'), findsNothing);
  for (var reading = 0; reading < 21; reading++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _pumpFrames(tester);
  expect(
    tutorial.stage,
    firstTest
        ? FieldTutorialStage.navigationReview
        : FieldTutorialStage.soilReview,
  );
  expect(save, findsNothing);
  expect(find.text('Step 3 of 5'), findsOneWidget);
  expect(find.text('Next'), findsNothing);
  await _tapPresentedTarget(
    tester,
    find.byKey(const ValueKey('tutorial_review_recommendation')),
  );
  expect(
    tutorial.stage,
    firstTest ? FieldTutorialStage.navigationSave : FieldTutorialStage.soilSave,
  );
  expect(find.text('Step 4 of 5'), findsOneWidget);
  expect(tester.widget<FilledButton>(save).onPressed, isNull);
  await _tapPresentedTarget(tester, find.text('Next'));
  expect(find.text('Step 5 of 5'), findsOneWidget);
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  await _tapPresentedTarget(tester, save);
  await tester.pump(const Duration(seconds: 3));
  await _pumpFrames(tester);
  expect(find.byType(SoilTestScreen), findsNothing);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _reveal(tester, finder);
  await tester.tap(finder);
  await _pumpFrames(tester);
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      250,
      scrollable: find.byType(Scrollable).last,
      maxScrolls: 30,
    );
  }
  await tester.ensureVisible(finder);
  // Apply the scroll before measuring a lazy list child for the tap.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _pumpFrames(WidgetTester tester) async {
  // Home cycles its background, and the map may load tiles. Keep pumps bounded.
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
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

class _TutorialGeolocator extends GeolocatorPlatform {
  Position? current = _position(7.8, 125.0);
  int lastKnownRequests = 0;
  int positionStreamRequests = 0;
  final _positions = StreamController<Position>.broadcast(sync: true);

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async {
    lastKnownRequests++;
    return current;
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    positionStreamRequests++;
    return _positions.stream;
  }

  @override
  Stream<ServiceStatus> getServiceStatusStream() => const Stream.empty();

  void emit(Position position) {
    current = position;
    _positions.add(position);
  }

  Future<void> close() => _positions.close();
}
