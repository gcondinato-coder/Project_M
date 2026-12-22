import 'package:flutter/foundation.dart';

import '../models/sampling_area.dart';
import '../models/soil_test_record.dart';

enum FieldTutorialStage {
  introduction,
  pinLocation,
  savePin,
  startNavigationTest,
  navigationReadings,
  navigationReview,
  navigationSave,
  openTestSoil,
  soilReadings,
  soilReview,
  soilSave,
  openPreviousTests,
  reviewSavedTest,
  complete,
}

/// Shares the current hands-on step across the dashboard and its routes.
class FieldTutorialController extends ChangeNotifier {
  FieldTutorialStage _stage = FieldTutorialStage.introduction;
  bool _isActive = false;
  SamplingArea? _practiceArea;
  String? _lastSavedTestId;

  FieldTutorialStage get stage => _stage;
  bool get isActive => _isActive;
  SamplingArea? get practiceArea => _practiceArea;
  String? get lastSavedTestId => _lastSavedTestId;

  void start() {
    _stage = FieldTutorialStage.introduction;
    _practiceArea = null;
    _lastSavedTestId = null;
    _isActive = true;
    notifyListeners();
  }

  void advanceTo(FieldTutorialStage stage) {
    if (!_isActive || _stage == stage) return;
    _stage = stage;
    notifyListeners();
  }

  void setPracticeArea(SamplingArea area) {
    if (!_isActive) return;
    _practiceArea = area;
    notifyListeners();
  }

  /// Called only after the test has been successfully saved on this phone.
  void recordSavedTest(SoilTestRecord record) {
    if (!_isActive || record.id == _lastSavedTestId) return;
    if (_stage == FieldTutorialStage.navigationSave) {
      if (record.areaId != _practiceArea?.id) return;
      _lastSavedTestId = record.id;
      advanceTo(FieldTutorialStage.openTestSoil);
    } else if (_stage == FieldTutorialStage.soilSave) {
      _lastSavedTestId = record.id;
      advanceTo(FieldTutorialStage.openPreviousTests);
    }
  }

  void completeReview(String recordId) {
    if (!_isActive ||
        _stage != FieldTutorialStage.reviewSavedTest ||
        recordId != _lastSavedTestId) {
      return;
    }
    _stage = FieldTutorialStage.complete;
    _isActive = false;
    notifyListeners();
  }

  void skip() {
    if (!_isActive) return;
    _isActive = false;
    notifyListeners();
  }
}
