import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/field_tutorial_controller.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:projectm/soil_test_screen.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _practiceArea = SamplingArea(
  id: 'practice-pin',
  name: 'Practice pin',
  latitude: 7.8,
  longitude: 125.0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocationService.shared.stopAutomaticTracking();
    await SoilBleService.shared.stopAutomaticConnection();
    LocationService.shared.position = Position(
      latitude: _practiceArea.latitude,
      longitude: _practiceArea.longitude,
      timestamp: DateTime.now(),
      accuracy: 3,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  });

  tearDown(() async {
    await LocationService.shared.stopAutomaticTracking();
    await SoilBleService.shared.stopAutomaticConnection();
  });

  for (final skipPoint in [
    'before readings',
    'during simulation',
    'after completed readings',
    'after reviewing the recommendation',
    'before saving',
  ]) {
    testWidgets('skipping $skipPoint preserves a savable simulated test', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tutorial = FieldTutorialController()
        ..start()
        ..setPracticeArea(_practiceArea)
        ..advanceTo(FieldTutorialStage.navigationReadings);
      try {
        await _openPracticeTest(tester, tutorial);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(find.text('Step 1 of 5'), findsOneWidget);
        final save = find.byKey(const ValueKey('soil_save_test'));
        final simulate = find.byKey(const ValueKey('soil_simulate_test'));
        if (skipPoint != 'before readings') {
          // The coachmark exposes the native Simulate control. The test
          // must not move the background to make the button reachable.
          expect(simulate.hitTestable(), findsOneWidget);
          await tester.tap(simulate);
          await tester.pump();
          expect(find.text('Step 2 of 5'), findsOneWidget);
          if (skipPoint != 'during simulation') {
            await _finishSimulation(tester);
            expect(tutorial.stage, FieldTutorialStage.navigationReview);
            expect(find.text('Step 3 of 5'), findsOneWidget);
          }
          if (skipPoint == 'after reviewing the recommendation' ||
              skipPoint == 'before saving') {
            await _tapPresentedTarget(
              tester,
              find.byKey(const ValueKey('tutorial_review_recommendation')),
            );
            expect(tutorial.stage, FieldTutorialStage.navigationSave);
            expect(find.text('Step 4 of 5'), findsOneWidget);
            expect(tester.widget<FilledButton>(save).onPressed, isNull);
            if (skipPoint == 'before saving') {
              await _tapPresentedTarget(tester, find.text('Next'));
              expect(find.text('Step 5 of 5'), findsOneWidget);
              expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
            }
          }
        }
        if (tutorial.stage != FieldTutorialStage.navigationSave) {
          expect(save, findsNothing);
        }
        if (skipPoint == 'during simulation') {
          expect(tutorial.stage, FieldTutorialStage.navigationReadings);
        }
        final skip = find.text('Skip tour');
        expect(skip.hitTestable(), findsOneWidget);
        await tester.tap(skip);
        await tester.pump();
        final skippedStage = tutorial.stage;
        if (skipPoint == 'during simulation') {
          await _finishSimulation(tester);
        } else if (skipPoint == 'before readings') {
          await _reveal(tester, simulate);
          await tester.tap(simulate);
          await _pumpFrames(tester);
        }
        expect(tutorial.isActive, isFalse);
        expect(tutorial.stage, skippedStage);
        expect(find.byType(GuidedTourOverlay), findsNothing);
        expect(
          find.byKey(const ValueKey('tutorial_review_recommendation')),
          findsNothing,
        );
        expect(find.text('Rhizophora mucronata'), findsOneWidget);
        await _reveal(tester, save);
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        await tester.tap(save);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        await _pumpFrames(tester);
        final records = await FieldDataStore.loadTests();
        expect(records, hasLength(1));
        expect(records.single.areaId, _practiceArea.id);
        expect(records.single.salinity, 32);
        expect(records.single.recommendedSpecies, 'Rhizophora mucronata');
        expect(tutorial.lastSavedTestId, isNull);
        expect(tutorial.stage, skippedStage);
        expect(find.byType(SoilTestScreen), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tutorial.dispose();
      }
    });
  }

  testWidgets('all five Soil frames work at 320 pixels with double text size', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tutorial = FieldTutorialController()
      ..start()
      ..setPracticeArea(_practiceArea)
      ..advanceTo(FieldTutorialStage.navigationReadings);
    try {
      await _openPracticeTest(tester, tutorial, textScale: 2);
      expect(find.text('Step 1 of 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final save = find.byKey(const ValueKey('soil_save_test'));
      final simulate = find.byKey(const ValueKey('soil_simulate_test'));
      expect(simulate.hitTestable(), findsOneWidget);
      await tester.tap(simulate);
      await tester.pump();
      expect(find.text('Step 2 of 5'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      await _finishSimulation(tester);
      expect(tutorial.stage, FieldTutorialStage.navigationReview);
      expect(find.text('Step 3 of 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tapPresentedTarget(
        tester,
        find.byKey(const ValueKey('tutorial_review_recommendation')),
      );
      expect(find.text('Step 4 of 5'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(tester.takeException(), isNull);
      await _tapPresentedTarget(tester, find.text('Next'));
      expect(find.text('Step 5 of 5'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await _tapPresentedTarget(tester, save);
      await tester.pump(const Duration(seconds: 3));
      await _pumpFrames(tester);
      final records = await FieldDataStore.loadTests();
      expect(records, hasLength(1));
      expect(records.single.salinity, 32);
      expect(tutorial.lastSavedTestId, records.single.id);
      expect(tutorial.stage, FieldTutorialStage.openTestSoil);
      expect(find.byType(SoilTestScreen), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tutorial.dispose();
    }
  });
}

Future<void> _openPracticeTest(
  WidgetTester tester,
  FieldTutorialController tutorial, {
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => SoilTestScreen(
                  area: _practiceArea,
                  isTemporaryHardwareTest: true,
                  tutorial: tutorial,
                ),
              ),
            ),
            child: const Text('Open practice test'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open practice test'));
  await _pumpFrames(tester);
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  final scrollable = find.descendant(
    of: find.byType(SoilTestScreen),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(target, 150, scrollable: scrollable.first);
  await tester.ensureVisible(target);
  await tester.pump();
}

Future<void> _finishSimulation(WidgetTester tester) async {
  for (var sample = 0; sample < 21; sample++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _pumpFrames(tester);
}

Future<void> _tapPresentedTarget(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pumpFrames(tester);
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
}
