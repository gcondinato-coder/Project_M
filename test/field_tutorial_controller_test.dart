import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/services/field_tutorial_controller.dart';

const _practiceArea = SamplingArea(
  id: 'practice-pin',
  name: 'Practice pin',
  latitude: 7.8,
  longitude: 125.0,
);

void main() {
  test(
    'saved practice records and reviewing the latest record finish the tour',
    () {
      final tutorial = FieldTutorialController();
      addTearDown(tutorial.dispose);
      tutorial.start();
      tutorial.setPracticeArea(_practiceArea);
      tutorial.advanceTo(FieldTutorialStage.navigationSave);
      tutorial.recordSavedTest(_record('navigation-test'));

      expect(tutorial.stage, FieldTutorialStage.openTestSoil);
      expect(tutorial.lastSavedTestId, 'navigation-test');
      expect(tutorial.isActive, isTrue);

      tutorial.advanceTo(FieldTutorialStage.soilSave);
      tutorial.recordSavedTest(_record('shortcut-test'));
      expect(tutorial.stage, FieldTutorialStage.openPreviousTests);
      expect(tutorial.lastSavedTestId, 'shortcut-test');

      // Opening Previous Tests alone does not finish the hands-on tutorial.
      tutorial.completeReview('shortcut-test');
      expect(tutorial.isActive, isTrue);
      tutorial.advanceTo(FieldTutorialStage.reviewSavedTest);
      tutorial.completeReview('navigation-test');
      expect(tutorial.stage, FieldTutorialStage.reviewSavedTest);
      expect(tutorial.isActive, isTrue);
      tutorial.completeReview('shortcut-test');
      expect(tutorial.stage, FieldTutorialStage.complete);
      expect(tutorial.isActive, isFalse);
    },
  );

  test(
    'unreviewed readings and a different area cannot satisfy the first test',
    () {
      final tutorial = FieldTutorialController();
      addTearDown(tutorial.dispose);
      tutorial.start();
      tutorial.setPracticeArea(_practiceArea);
      tutorial.advanceTo(FieldTutorialStage.navigationReadings);
      tutorial.recordSavedTest(_record('premature-test'));
      expect(tutorial.stage, FieldTutorialStage.navigationReadings);
      expect(tutorial.lastSavedTestId, isNull);

      tutorial.advanceTo(FieldTutorialStage.navigationSave);
      tutorial.recordSavedTest(_record('other-test', areaId: 'another-area'));
      expect(tutorial.stage, FieldTutorialStage.navigationSave);
      expect(tutorial.lastSavedTestId, isNull);

      tutorial.recordSavedTest(_record('practice-test'));
      expect(tutorial.stage, FieldTutorialStage.openTestSoil);
      tutorial.advanceTo(FieldTutorialStage.soilSave);
      tutorial.recordSavedTest(_record('practice-test'));
      expect(tutorial.stage, FieldTutorialStage.soilSave);
      expect(tutorial.lastSavedTestId, 'practice-test');
    },
  );

  test('skipping blocks delayed route callbacks and replay starts fresh', () {
    final tutorial = FieldTutorialController();
    addTearDown(tutorial.dispose);
    tutorial.start();
    tutorial.setPracticeArea(_practiceArea);
    tutorial.advanceTo(FieldTutorialStage.navigationSave);
    tutorial.recordSavedTest(_record('first-test'));
    tutorial.advanceTo(FieldTutorialStage.soilSave);
    tutorial.skip();

    tutorial.recordSavedTest(_record('late-test'));
    tutorial.advanceTo(FieldTutorialStage.reviewSavedTest);
    tutorial.completeReview('first-test');
    expect(tutorial.isActive, isFalse);
    expect(tutorial.stage, FieldTutorialStage.soilSave);
    expect(tutorial.lastSavedTestId, 'first-test');

    tutorial.start();
    expect(tutorial.isActive, isTrue);
    expect(tutorial.stage, FieldTutorialStage.introduction);
    expect(tutorial.practiceArea, isNull);
    expect(tutorial.lastSavedTestId, isNull);
  });
}

SoilTestRecord _record(String id, {String areaId = 'practice-pin'}) =>
    SoilTestRecord(
      id: id,
      areaId: areaId,
      areaName: 'Practice pin',
      recordedAt: DateTime.utc(2026, 10, 4, 12),
      salinity: 32,
      ph: 7.8,
      soilType: 'Clay',
      moisture: 95,
      nitrogen: 1450,
      phosphorus: 14.5,
      potassium: 290,
      recommendedSpecies: 'Rhizophora',
    );
