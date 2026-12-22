import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:projectm/soil_test_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _area = SamplingArea(
  id: 'validation-area',
  name: 'Validation area',
  latitude: 7.8,
  longitude: 125,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SoilBleService.shared.stopAutomaticConnection();
    SoilBleService.shared.clearReadings();
    await LocationService.shared.stopAutomaticTracking();
    LocationService.shared.position = _position();
  });

  tearDown(() async {
    await SoilBleService.shared.stopAutomaticConnection();
    SoilBleService.shared.clearReadings();
    await LocationService.shared.stopAutomaticTracking();
  });

  testWidgets('editing a manual reading cancels the pending calculation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: SoilTestScreen(area: _area)),
    );
    await _fillManualReadings(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sandy clay').last);
    await tester.pumpAndSettle();

    final run = find.byKey(const ValueKey('soil_run_test'));
    final save = find.byKey(const ValueKey('soil_save_test'));
    await tester.tap(run);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(_field('pH'), '');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    expect(tester.widget<OutlinedButton>(run).onPressed, isNotNull);
    expect(save, findsNothing);
    expect(find.text('Rhizophora mucronata'), findsNothing);

    await tester.enterText(_field('pH'), '7.8');
    await tester.tap(run);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    expect(find.text('Rhizophora mucronata'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('redo clears manual readings and preserves saved history', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await FieldDataStore.saveTest(
      SoilTestRecord(
        id: 'previous-test',
        areaId: _area.id,
        areaName: _area.name,
        recordedAt: DateTime.utc(2026, 11, 18),
        salinity: 30,
        ph: 7,
        soilType: 'sandy clay',
        moisture: 90,
        nitrogen: 1000,
        phosphorus: 10,
        potassium: 200,
        recommendedSpecies: 'Rhizophora mucronata',
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(home: SoilTestScreen(area: _area)),
    );
    final redo = find.byKey(const ValueKey('soil_redo_test'));
    final save = find.byKey(const ValueKey('soil_save_test'));
    final run = find.byKey(const ValueKey('soil_run_test'));
    expect(redo, findsNothing);
    await _fillManualReadings(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sandy clay').last);
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.scrollUntilVisible(
      redo,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(redo);
    await tester.pump();
    await tester.pump();

    final clearedFields = tester.widgetList<TextField>(find.byType(TextField));
    expect(clearedFields, hasLength(6));
    for (final field in clearedFields) {
      expect(field.controller!.text, isEmpty);
    }
    expect(
      tester
          .state<FormFieldState<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .value,
      isNull,
    );
    expect(save, findsNothing);
    expect(redo, findsNothing);
    expect(find.text('Rhizophora mucronata'), findsNothing);
    expect((await FieldDataStore.loadTests()).single.id, 'previous-test');
    await _fillManualReadings(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sandy clay').last);
    await tester.pumpAndSettle();
    await tester.tap(run);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.scrollUntilVisible(
      save,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect((await FieldDataStore.loadTests()).single.id, 'previous-test');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('redo outside the sampling area preserves the existing result', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: SoilTestScreen(area: _area, isTemporaryHardwareTest: true),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('soil_simulate_test')));
    await tester.pump();
    final redo = find.byKey(const ValueKey('soil_redo_test'));
    await tester.scrollUntilVisible(redo, 150);
    LocationService.shared.position = _position(latitude: 7.801);
    await tester.tap(redo);
    await tester.pump();

    expect(
      find.text(
        'Move within 15 meters of the sampling pin before starting a soil test.',
      ),
      findsOneWidget,
    );
    expect(redo, findsOneWidget);
    final save = find.byKey(const ValueKey('soil_save_test'));
    await tester.scrollUntilVisible(save, 150);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect(await FieldDataStore.loadTests(), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('a manual test requires a selected soil type', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: SoilTestScreen(area: _area)),
    );
    await _fillManualReadings(tester);
    await tester.tap(find.byKey(const ValueKey('soil_run_test')));
    await tester.pump();
    expect(find.text('Choose the soil type.'), findsOneWidget);
    expect(find.byKey(const ValueKey('soil_save_test')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final invalidValue in ['NaN', 'Infinity', '-Infinity']) {
    testWidgets('manual input rejects $invalidValue', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: SoilTestScreen(area: _area)),
      );
      await _fillManualReadings(tester);
      await tester.enterText(_field('pH'), invalidValue);
      await tester.tap(find.byKey(const ValueKey('soil_run_test')));
      await tester.pump();

      expect(find.text('Enter a finite numeric reading.'), findsOneWidget);
      expect(find.byKey(const ValueKey('soil_save_test')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  for (final hardware in [false, true]) {
    testWidgets(
      'a mapped-area ${hardware ? 'simulation' : 'run'} rechecks GPS before starting',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: SoilTestScreen(
              area: _area,
              isTemporaryHardwareTest: hardware,
            ),
          ),
        );
        await tester.pump();
        if (!hardware) {
          await _fillManualReadings(tester);
          await tester.tap(find.byType(DropdownButtonFormField<String>));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Sandy clay').last);
          await tester.pumpAndSettle();
        }
        final action = find.byKey(
          ValueKey(hardware ? 'soil_simulate_test' : 'soil_run_test'),
        );
        LocationService.shared.position = _position(latitude: 7.801);
        await tester.tap(action);
        await tester.pump();
        expect(
          find.text(
            'Move within 15 meters of the sampling pin before starting a soil test.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('soil_save_test')), findsNothing);
        expect(find.text('Simulated result'), findsNothing);

        LocationService.shared.position = _position();
        await tester.tap(action);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.text('Rhizophora mucronata'), findsOneWidget);
        expect(find.byKey(const ValueKey('soil_save_test')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets('the Home hardware shortcut can simulate without GPS', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LocationService.shared.position = null;
    await tester.pumpWidget(
      const MaterialApp(
        home: SoilTestScreen(
          area: SamplingArea(
            id: 'temporary_hardware_test',
            name: 'Temporary Hardware Test',
            latitude: 0,
            longitude: 0,
          ),
          isTemporaryHardwareTest: true,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('soil_simulate_test')));
    await tester.pump();
    expect(find.text('Simulated result'), findsOneWidget);
    final save = find.byKey(const ValueKey('soil_save_test'));
    await tester.scrollUntilVisible(save, 150);
    await tester.ensureVisible(save);
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'hardware readings outside reference ranges show a closest match',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SoilBleService.shared.lastReading = const SoilReadings(
        salinity: 40,
        ph: 7,
        moisture: 60,
        nitrogen: 800,
        phosphorus: 8,
        potassium: 150,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: SoilTestScreen(area: _area, isTemporaryHardwareTest: true),
        ),
      );
      await tester.pump();

      expect(find.text('Closest mangrove match'), findsOneWidget);
      expect(find.textContaining('matches 5 of 6 parameters'), findsOneWidget);
      expect(find.text('Best mangrove for these parameters'), findsNothing);
      expect(
        find.textContaining('Soil type in reference table:'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _fillManualReadings(WidgetTester tester) async {
  for (final entry in {
    'Salinity (ppt)': '32',
    'pH': '7.8',
    'Soil moisture (%)': '95',
    'Soil nitrogen (mg/kg)': '1450',
    'Soil phosphorus (mg/kg)': '14.5',
    'Soil potassium (mg/kg)': '290',
  }.entries) {
    await tester.enterText(_field(entry.key), entry.value);
  }
}

Position _position({double latitude = 7.8}) => Position(
  latitude: latitude,
  longitude: 125,
  timestamp: DateTime.now(),
  accuracy: 3,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);
