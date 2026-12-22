import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'app_theme.dart' as app;
import 'models/mangrove_recommendation.dart';
import 'models/sampling_area.dart';
import 'models/soil_test_record.dart';
import 'services/app_notifications.dart';
import 'services/field_tutorial_controller.dart';
import 'services/location_service.dart';
import 'services/soil_ble_service.dart';
import 'services/soil_sync_service.dart';
import 'widgets/guided_tour_overlay.dart';
import 'widgets/three_dot_loading.dart';

class SoilTestScreen extends StatefulWidget {
  const SoilTestScreen({
    super.key,
    required this.area,
    this.isTemporaryHardwareTest = false,
    this.tutorial,
  });

  final SamplingArea area;
  final bool isTemporaryHardwareTest;
  final FieldTutorialController? tutorial;

  @override
  State<SoilTestScreen> createState() => _SoilTestScreenState();
}

class _SoilTestScreenState extends State<SoilTestScreen> {
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  final _testActionsTutorialKey = GlobalKey();
  final _readingProgressTutorialKey = GlobalKey();
  final _readingsReviewTutorialKey = GlobalKey();
  final _reviewActionTutorialKey = GlobalKey();
  final _recommendationTutorialKey = GlobalKey();
  final _saveTutorialKey = GlobalKey();
  final _salinityController = TextEditingController();
  final _phController = TextEditingController();
  final _moistureController = TextEditingController();
  final _nitrogenController = TextEditingController();
  final _phosphorusController = TextEditingController();
  final _potassiumController = TextEditingController();
  final _bleService = SoilBleService.shared;
  final _bluetoothSubscriptions = <StreamSubscription<dynamic>>[];

  bool _saving = false;
  bool _runningTest = false;
  int _completedReadings = 0;
  int _totalReadings = 20;
  int _testRunId = 0;
  String? _soilType;
  String? _bluetoothStatus;
  MangroveRecommendation? _recommendation;
  MangroveMatch? _recommendationMatch;
  bool _hasCheckedRecommendation = false;
  bool _isSimulated = false;
  bool _hasCompletedTutorialReading = false;
  bool _tutorialHardwareRunStarted = false;
  bool _runningTutorialSimulation = false;
  bool _recommendationExplained = false;
  late final bool _useEagerLayout;
  Widget? _tutorialOverlay;
  Object? _tutorialOverlayIdentity;
  late final bool _isNavigationTutorial;

  bool get _tutorialActive => widget.tutorial?.isActive ?? false;

  FieldTutorialStage get _tutorialReadingStage => _isNavigationTutorial
      ? FieldTutorialStage.navigationReadings
      : FieldTutorialStage.soilReadings;

  FieldTutorialStage get _tutorialReviewStage => _isNavigationTutorial
      ? FieldTutorialStage.navigationReview
      : FieldTutorialStage.soilReview;

  FieldTutorialStage get _tutorialSaveStage => _isNavigationTutorial
      ? FieldTutorialStage.navigationSave
      : FieldTutorialStage.soilSave;

  bool get _canSaveTutorialTest =>
      !_tutorialActive ||
      (_hasCompletedTutorialReading &&
          _hasCheckedRecommendation &&
          _recommendationExplained &&
          widget.tutorial!.stage == _tutorialSaveStage);

  @override
  void initState() {
    super.initState();
    _useEagerLayout = _tutorialActive;
    if (_useEagerLayout) {
      LocationService.shared.addListener(_handleTutorialLocationChanged);
    }
    _isNavigationTutorial =
        widget.tutorial?.stage == FieldTutorialStage.navigationReadings;
    widget.tutorial?.addListener(_handleTutorialChanged);
    if (!widget.isTemporaryHardwareTest) return;
    _bluetoothStatus = _bleService.status.value;
    _runningTest = _bleService.isTestRunning;
    _bleService.status.addListener(_handleBluetoothStatus);
    _bluetoothSubscriptions.addAll([
      _bleService.readings.listen(_applySensorReadings),
      _bleService.progress.listen(_handleTestProgress),
      _bleService.testFinished.listen(_handleTestFinished),
    ]);
    final reading = _bleService.lastReading;
    if (reading != null) _applySensorReadings(reading);
    final progress = _bleService.lastProgress;
    if (progress != null && _runningTest) _handleTestProgress(progress);
    if (!_tutorialActive) {
      unawaited(_bleService.startAutomaticConnection());
    }
  }

  @override
  void dispose() {
    LocationService.shared.removeListener(_handleTutorialLocationChanged);
    widget.tutorial?.removeListener(_handleTutorialChanged);
    _salinityController.dispose();
    _phController.dispose();
    _moistureController.dispose();
    _nitrogenController.dispose();
    _phosphorusController.dispose();
    _potassiumController.dispose();
    _scrollController.dispose();
    if (widget.isTemporaryHardwareTest) {
      _bleService.status.removeListener(_handleBluetoothStatus);
      for (final subscription in _bluetoothSubscriptions) {
        unawaited(subscription.cancel());
      }
      _bleService.clearReadings();
    }
    super.dispose();
  }

  Future<void> _runTest() async {
    if (_runningTest || _saving) return;
    if (!_checkTestLocation()) return;
    if (_tutorialActive && !widget.isTemporaryHardwareTest) {
      await _simulateTest();
      return;
    }

    if (widget.isTemporaryHardwareTest) {
      if (!_bleService.isConnected) {
        setState(() => _bluetoothStatus = _bleService.status.value);
        unawaited(_bleService.startAutomaticConnection());
        return;
      }
      setState(() {
        _hasCompletedTutorialReading = false;
        _recommendationExplained = false;
        _tutorialHardwareRunStarted = _tutorialActive;
        if (_isSimulated) _clearReadingControllers();
        _isSimulated = false;
        _runningTest = true;
        _completedReadings = 0;
        _totalReadings = 20;
        _soilType = null;
        _recommendation = null;
        _recommendationMatch = null;
        _hasCheckedRecommendation = false;
        _bluetoothStatus = 'Starting the ESP32 soil test…';
      });
      if (_tutorialActive) {
        widget.tutorial!.advanceTo(_tutorialReadingStage);
      }
      try {
        await _bleService.startTest();
      } on Object catch (error) {
        if (!mounted) return;
        setState(() {
          _tutorialHardwareRunStarted = false;
          _runningTest = false;
          _bluetoothStatus = 'Could not start the ESP32 test: $error';
        });
      }
      return;
    }

    if (!(_formKey.currentState?.validate() ?? false)) return;
    final soilType = _soilType;
    if (soilType == null) return;
    final salinity = _number(_salinityController);
    final ph = _number(_phController);
    final moisture = _number(_moistureController);
    final nitrogen = _number(_nitrogenController);
    final phosphorus = _number(_phosphorusController);
    final potassium = _number(_potassiumController);
    final runId = ++_testRunId;
    setState(() => _runningTest = true);
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted || runId != _testRunId) return;

    final recommendation = MangroveRecommendation.findBest(
      salinity: salinity,
      ph: ph,
      soilType: soilType,
      moisture: moisture,
      nitrogen: nitrogen,
      phosphorus: phosphorus,
      potassium: potassium,
    );
    setState(() {
      _recommendation = recommendation;
      _recommendationMatch = null;
      _hasCheckedRecommendation = true;
      _runningTest = false;
    });
  }

  Future<void> _simulateTest() async {
    if (_runningTest || _saving || _bleService.isTestRunning) return;
    if (!_checkTestLocation()) return;
    final runId = ++_testRunId;
    if (_tutorialActive) {
      setState(() {
        _clearReadingControllers();
        _resetResult();
        _tutorialHardwareRunStarted = false;
        _runningTutorialSimulation = true;
        _runningTest = true;
        _completedReadings = 0;
        _totalReadings = 20;
        _bluetoothStatus = 'Collecting simulated practice readings…';
      });
      widget.tutorial!.advanceTo(_tutorialReadingStage);
      for (var sample = 1; sample <= 20; sample++) {
        await Future<void>.delayed(const Duration(milliseconds: 45));
        if (!mounted || runId != _testRunId) return;
        setState(() => _completedReadings = sample);
      }
    }
    setState(() {
      _isSimulated = true;
      _runningTutorialSimulation = false;
      _runningTest = false;
      _completedReadings = _tutorialActive ? _totalReadings : 0;
      _setReadingControllers(
        const SoilReadings(
          salinity: 32,
          ph: 7.8,
          moisture: 95,
          nitrogen: 1450,
          phosphorus: 14.5,
          potassium: 290,
        ),
      );
      if (_tutorialActive) {
        _hasCompletedTutorialReading = true;
        _recommendation = null;
        _recommendationMatch = null;
        _hasCheckedRecommendation = false;
        _bluetoothStatus = 'Simulated practice readings are ready.';
      } else {
        _recommendFromReadings();
      }
    });
    if (_tutorialActive) {
      widget.tutorial!.advanceTo(_tutorialReviewStage);
    }
  }

  Future<void> _stopTest() async {
    setState(() {
      _testRunId++;
      _hasCompletedTutorialReading = false;
      _recommendationExplained = false;
      _tutorialHardwareRunStarted = false;
      _runningTutorialSimulation = false;
      _runningTest = false;
      _completedReadings = 0;
      _bluetoothStatus = 'Stopping test…';
    });
    if (_tutorialActive) {
      widget.tutorial!.advanceTo(_tutorialReadingStage);
    }
    try {
      await _bleService.stopTest();
      if (!mounted) return;
      setState(
        () => _bluetoothStatus = 'Test stopped. ESP32 remains connected.',
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _bluetoothStatus = 'Could not stop the test: $error');
    }
  }

  Future<void> _redoTest() async {
    if (_runningTest ||
        _saving ||
        _bleService.isTestRunning ||
        !_hasCheckedRecommendation ||
        _tutorialActive) {
      return;
    }
    if (!_checkTestLocation()) return;
    final wasSimulated = _isSimulated;
    if (widget.isTemporaryHardwareTest &&
        !wasSimulated &&
        !_bleService.isConnected) {
      AppNotifications.show(
        context,
        message: 'Connect to the ESP32 before redoing the test.',
        owner: this,
        shouldShow: () => mounted,
      );
      unawaited(_bleService.startAutomaticConnection());
      return;
    }

    _clearTest();
    FocusScope.of(context).unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
    if (wasSimulated) {
      await _simulateTest();
      if (!mounted) return;
      AppNotifications.show(
        context,
        message: 'New simulated readings are ready.',
        owner: this,
        shouldShow: () => mounted,
      );
    } else if (widget.isTemporaryHardwareTest) {
      await _runTest();
    } else {
      AppNotifications.show(
        context,
        message: 'Enter new readings, then tap Run test.',
        owner: this,
        shouldShow: () => mounted,
      );
    }
  }

  void _clearTest() {
    if (_runningTest || _saving) return;
    _bleService.clearReadings();
    _testRunId++;
    setState(() {
      _clearReadingControllers();
      _hasCompletedTutorialReading = false;
      _recommendationExplained = false;
      _tutorialHardwareRunStarted = false;
      _runningTutorialSimulation = false;
      _isSimulated = false;
      _soilType = null;
      _recommendation = null;
      _recommendationMatch = null;
      _hasCheckedRecommendation = false;
      _completedReadings = 0;
      _totalReadings = 20;
    });
    if (_tutorialActive) {
      widget.tutorial!.advanceTo(_tutorialReadingStage);
    }
  }

  void _handleTutorialChanged() {
    if (!mounted) return;
    setState(() {
      if (!_tutorialActive &&
          _hasCompletedTutorialReading &&
          !_hasCheckedRecommendation &&
          !_runningTest) {
        _recommendFromReadings();
      }
    });
  }

  void _handleTutorialLocationChanged() {
    if (mounted && _tutorialActive) setState(() {});
  }

  void _refreshTutorialGps() {
    AppNotifications.clear(context);
    unawaited(LocationService.shared.refresh());
  }

  bool _checkTestLocation() {
    if (!_tutorialActive && widget.area.id == 'temporary_hardware_test') {
      return true;
    }
    final area = _tutorialActive
        ? widget.tutorial!.practiceArea ?? widget.area
        : widget.area;
    final position = LocationService.shared.position;
    final distance = position == null
        ? null
        : Geolocator.distanceBetween(
            position.latitude,
            position.longitude,
            area.latitude,
            area.longitude,
          );
    if (distance != null && distance <= 15) return true;
    AppNotifications.show(
      context,
      message: distance == null
          ? _tutorialActive
                ? 'Wait for your GPS location before starting the practice test.'
                : 'Wait for your GPS location before starting a soil test.'
          : _tutorialActive
          ? 'Move within 15 meters of your practice pin before starting a soil test.'
          : 'Move within 15 meters of the sampling pin before starting a soil test.',
      actionLabel: distance == null ? 'Refresh GPS' : null,
      duration: const Duration(seconds: 4),
      onAction: distance == null
          ? () => unawaited(LocationService.shared.refresh())
          : null,
      owner: this,
      shouldShow: () => mounted,
    );
    return false;
  }

  void _reviewTutorialRecommendation() {
    if (!_tutorialActive ||
        widget.tutorial!.stage != _tutorialReviewStage ||
        !_hasCompletedTutorialReading ||
        _runningTest ||
        _saving) {
      return;
    }
    setState(() {
      _recommendationExplained = false;
      _recommendFromReadings();
    });
    if (_hasCheckedRecommendation) {
      widget.tutorial!.advanceTo(_tutorialSaveStage);
    }
  }

  void _clearReadingControllers() {
    for (final controller in [
      _salinityController,
      _phController,
      _moistureController,
      _nitrogenController,
      _phosphorusController,
      _potassiumController,
    ]) {
      controller.clear();
    }
  }

  void _handleBluetoothStatus() {
    if (!mounted) return;
    if (_runningTutorialSimulation || (_tutorialActive && _isSimulated)) {
      return;
    }
    setState(() {
      _bluetoothStatus = _bleService.status.value;
      if (!_bleService.isConnected) {
        _runningTest = false;
        _completedReadings = 0;
        _tutorialHardwareRunStarted = false;
      } else {
        _runningTest = _bleService.isTestRunning;
        if (_runningTest && _isSimulated) {
          _clearReadingControllers();
          _resetResult();
        }
      }
    });
  }

  void _handleTestProgress(SoilTestProgress progress) {
    if (!mounted) return;
    if (_tutorialActive && !_tutorialHardwareRunStarted) return;
    setState(() {
      if (_isSimulated) _clearReadingControllers();
      _resetResult();
      _runningTest = _bleService.isTestRunning;
      _completedReadings = progress.completed;
      _totalReadings = progress.total;
      _bluetoothStatus = 'Reading ${progress.completed} of ${progress.total}…';
    });
  }

  void _handleTestFinished(bool succeeded) {
    if (!mounted) return;
    if (_tutorialActive && !_tutorialHardwareRunStarted) {
      if (!_runningTutorialSimulation && _runningTest) {
        setState(() => _runningTest = false);
      }
      return;
    }
    if (succeeded) return;
    setState(() {
      _hasCompletedTutorialReading = false;
      _tutorialHardwareRunStarted = false;
      _runningTest = false;
      _completedReadings = 0;
    });
  }

  void _applySensorReadings(SoilReadings readings) {
    if (!mounted) return;
    if (_tutorialActive && !_tutorialHardwareRunStarted) return;
    final completedTutorialReading =
        _tutorialActive &&
        _tutorialHardwareRunStarted &&
        readings.isFinal &&
        widget.tutorial!.stage == _tutorialReadingStage;
    setState(() {
      _isSimulated = false;
      if (!readings.isFinal) _resetResult();
      _runningTest = !readings.isFinal;
      _setReadingControllers(readings);
      if (readings.sampleNumber != null) {
        _completedReadings = readings.sampleNumber!;
      }
      if (readings.totalSamples != null) {
        _totalReadings = readings.totalSamples!;
      }
      if (readings.isFinal) {
        _runningTest = false;
        _completedReadings = _totalReadings;
        if (_tutorialActive) {
          _hasCompletedTutorialReading = completedTutorialReading;
          _tutorialHardwareRunStarted = false;
          _recommendation = null;
          _recommendationMatch = null;
          _hasCheckedRecommendation = false;
        } else {
          _recommendFromReadings();
        }
        _bluetoothStatus = 'ESP32 final average received.';
      } else {
        _bluetoothStatus =
            'Live reading ${readings.sampleNumber ?? ''} received.';
      }
    });
    if (completedTutorialReading) {
      widget.tutorial!.advanceTo(_tutorialReviewStage);
    }
  }

  void _setReadingControllers(SoilReadings readings) {
    if (readings.salinity != null) {
      _salinityController.text = readings.salinity.toString();
    }
    _phController.text = readings.ph.toString();
    _moistureController.text = readings.moisture.toString();
    _nitrogenController.text = readings.nitrogen.toString();
    _phosphorusController.text = readings.phosphorus.toString();
    _potassiumController.text = readings.potassium.toString();
  }

  void _recommendFromReadings() {
    final match = MangroveRecommendation.findBestMatchForParameters(
      salinity: _number(_salinityController),
      ph: _number(_phController),
      moisture: _number(_moistureController),
      nitrogen: _number(_nitrogenController),
      phosphorus: _number(_phosphorusController),
      potassium: _number(_potassiumController),
    );
    _recommendationMatch = match;
    _recommendation = match.recommendation;
    _soilType = match.recommendation.soilTypeLabel;
    _hasCheckedRecommendation = true;
  }

  void _resetResult() {
    _hasCompletedTutorialReading = false;
    _recommendationExplained = false;
    _isSimulated = false;
    _soilType = null;
    _recommendation = null;
    _recommendationMatch = null;
    _hasCheckedRecommendation = false;
  }

  void _resetRecommendation(String _) {
    _testRunId++;
    setState(() {
      _hasCompletedTutorialReading = false;
      _runningTest = false;
      _hasCheckedRecommendation = false;
      _recommendation = null;
      _recommendationMatch = null;
    });
  }

  double _number(TextEditingController controller) =>
      double.parse(controller.text.trim());

  Future<void> _save() async {
    if (_saving ||
        !_canSaveTutorialTest ||
        _runningTest ||
        (widget.isTemporaryHardwareTest && _bleService.isTestRunning) ||
        !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() => _saving = true);
    final wasSimulated = _isSimulated;
    final savedAt = DateTime.now();
    final record = SoilTestRecord(
      id: savedAt.microsecondsSinceEpoch.toString(),
      areaId: widget.area.id,
      areaName: widget.area.name,
      pointId: _tutorialActive ? null : widget.area.pointId,
      readingCount: _completedReadings > 0 ? _completedReadings : 1,
      recordedAt: savedAt,
      salinity: _number(_salinityController),
      ph: _number(_phController),
      soilType: _soilType,
      moisture: _number(_moistureController),
      nitrogen: _number(_nitrogenController),
      phosphorus: _number(_phosphorusController),
      potassium: _number(_potassiumController),
      recommendedSpecies: _recommendation?.species,
    );
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              decoration: BoxDecoration(
                color: app.themedColor(context, app.appPaper),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: app
                        .themedColor(context, app.appBark)
                        .withValues(alpha: 0.22),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.save_outlined,
                    color: app.themedColor(context, app.appLeaf),
                    size: 26,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Saving soil test',
                    style: TextStyle(
                      color: app.themedColor(context, app.appBark),
                      fontFamily: app.appFontSerif,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 12),
                  ThreeDotLoading(
                    color: app.themedColor(context, app.appLeaf),
                    dotSize: 7,
                    travelDistance: 4,
                    dotCount: 4,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    try {
      await Future.wait<void>([
        SoilSyncService.shared.saveTest(record),
        Future<void>.delayed(const Duration(seconds: 2)),
      ]);
      if (!mounted) return;
      if (navigator.canPop()) navigator.pop();
      if (_tutorialActive && _canSaveTutorialTest) {
        widget.tutorial!.recordSavedTest(record);
      }
      final localizations = MaterialLocalizations.of(context);
      final date = localizations.formatMediumDate(record.recordedAt.toLocal());
      final time = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(record.recordedAt.toLocal()),
        alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat,
      );
      final message = wasSimulated
          ? 'Simulated soil test saved.'
          : 'Soil test saved.';
      final syncMessage = record.pointId == null
          ? 'Saved on this phone only. Choose a website-assigned point to upload readings.'
          : SoilSyncService.shared.status.configured
          ? 'Saved on this phone. Syncing will retry automatically.'
          : 'Saved on this phone. Database sync is not connected yet.';
      AppNotifications.show(
        context,
        message: '$message\n$syncMessage\nDate: $date\nTime: $time',
        duration: const Duration(seconds: 6),
        backgroundColor: app.themedColor(context, app.appLeaf),
      );
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      if (navigator.canPop()) navigator.pop();
      setState(() => _saving = false);
      AppNotifications.show(
        context,
        message: 'Could not save the soil test: $error',
        duration: const Duration(seconds: 4),
        owner: this,
        shouldShow: () => mounted,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hardware = widget.isTemporaryHardwareTest || _tutorialActive;
    final tutorialStepIndex = _tutorialStepIndex;
    final children = <Widget>[
      if (!hardware) ...[
        Text(
          'Test unlocked for ${widget.area.name}. This test saves on this phone first.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        SizedBox(height: 16),
      ],
      if (hardware) ...[
        Text(
          _bluetoothStatus ?? _bleService.status.value,
          style: TextStyle(
            color: app.themedColor(context, app.appMutedOlive),
            fontWeight: FontWeight.w700,
          ),
        ),
        if (_runningTest) ...[
          SizedBox(height: 14),
          Column(
            key: _readingProgressTutorialKey,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LiveReadingIndicator(
                status: _bluetoothStatus ?? 'Waiting for the first reading…',
                completed: _completedReadings,
                total: _totalReadings,
                isSimulated: _runningTutorialSimulation,
              ),
              if (_tutorialActive && !_runningTutorialSimulation) ...[
                SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _stopTest,
                  icon: Icon(Icons.stop_circle_outlined),
                  label: Text('Stop test'),
                ),
              ],
            ],
          ),
        ],
        SizedBox(height: 12),
      ],
      if (hardware && _hasCheckedRecommendation) ...[
        SizedBox(
          key: _recommendationTutorialKey,
          child: _RecommendationCard(
            recommendation: _recommendation,
            match: _recommendationMatch,
          ),
        ),
        SizedBox(height: 14),
      ],
      Column(
        key: _readingsReviewTutorialKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Form(
            key: _formKey,
            child: hardware ? _hardwareResults() : _manualFields(),
          ),
          if (_tutorialActive &&
              widget.tutorial!.stage == _tutorialReviewStage) ...[
            SizedBox(height: 12),
            ConstrainedBox(
              key: _reviewActionTutorialKey,
              constraints: const BoxConstraints(minHeight: 48),
              child: FilledButton.icon(
                key: const ValueKey('tutorial_review_recommendation'),
                onPressed:
                    _hasCompletedTutorialReading && !_runningTest && !_saving
                    ? _reviewTutorialRecommendation
                    : null,
                icon: Icon(Icons.eco_outlined),
                label: Text('Review recommendation'),
              ),
            ),
          ],
        ],
      ),
      SizedBox(height: hardware ? 10 : 14),
      _actions(hardware),
      if (_hasCheckedRecommendation) ...[
        SizedBox(height: 14),
        if (!hardware) ...[
          _RecommendationCard(
            recommendation: _recommendation,
            match: _recommendationMatch,
          ),
          SizedBox(height: 14),
        ],
        if (!_tutorialActive) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: OutlinedButton.icon(
              key: const ValueKey('soil_redo_test'),
              onPressed: _saving || _runningTest || _bleService.isTestRunning
                  ? null
                  : _redoTest,
              icon: Icon(Icons.replay_rounded),
              label: Text('Redo test'),
            ),
          ),
          SizedBox(height: 8),
        ],
        ConstrainedBox(
          key: _saveTutorialKey,
          constraints: const BoxConstraints(minHeight: 50),
          child: FilledButton.icon(
            key: const ValueKey('soil_save_test'),
            onPressed: _saving || _runningTest || !_canSaveTutorialTest
                ? null
                : _save,
            icon: Icon(Icons.save_outlined),
            label: Text(
              _saving
                  ? 'Saving…'
                  : _isSimulated
                  ? 'Save simulated test'
                  : 'Save test on this phone',
            ),
          ),
        ),
      ],
    ];
    final scaffold = Scaffold(
      backgroundColor: app.themedColor(context, app.appPaper),
      appBar: AppBar(
        title: Text(hardware ? 'Test soil hardware' : 'Record soil test'),
      ),
      body: SafeArea(
        top: false,
        // Keep all tour targets mounted so the frame can reveal each one.
        // Retain this layout after skipping to preserve the current readings.
        child: _useEagerLayout
            ? SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              )
            : ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(16),
                children: children,
              ),
      ),
    );
    return Stack(
      children: [
        scaffold,
        if (tutorialStepIndex != null)
          Positioned.fill(child: _buildTutorialOverlay(tutorialStepIndex)),
      ],
    );
  }

  Widget _buildTutorialOverlay(int stepIndex) {
    final identity = (
      stepIndex,
      _saving,
      LocationService.shared.position == null,
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context).scale(14),
      stepIndex == 1 ? null : _bluetoothStatus,
    );
    if (_tutorialOverlayIdentity == identity) return _tutorialOverlay!;
    _tutorialOverlayIdentity = identity;
    // Reading samples arrive faster than the reveal animation. Reuse the
    // overlay during a phase so the progress frame can remain visible.
    return _tutorialOverlay = GuidedTourOverlay(
      key: ValueKey('soil-tutorial-$stepIndex'),
      steps: _tutorialSteps,
      initialStepIndex: stepIndex,
      allowBack: false,
      onSkip: widget.tutorial!.skip,
      onFinish: widget.tutorial!.skip,
      onStepChanged: (index) {
        if (index == 4 && widget.tutorial!.stage == _tutorialSaveStage) {
          setState(() => _recommendationExplained = true);
        }
      },
    );
  }

  int? get _tutorialStepIndex {
    if (!_tutorialActive) return null;
    final stage = widget.tutorial!.stage;
    if (stage == _tutorialReadingStage) {
      return _runningTest ? 1 : 0;
    }
    if (stage == _tutorialReviewStage) return 2;
    if (stage == _tutorialSaveStage) {
      return _recommendationExplained ? 4 : 3;
    }
    return null;
  }

  List<GuidedTourStep> get _tutorialSteps => [
    GuidedTourStep(
      targetKey: _testActionsTutorialKey,
      title: _isNavigationTutorial
          ? 'Complete your first practice test'
          : 'Practice using Test Soil',
      description:
          'Tap Simulate to collect 20 practice readings. With a connected ESP32, you can tap Run test to use the soil sensor instead.',
      tip:
          'Simulation is for testing only. Stay within 15 meters of your practice pin before starting a test.',
      icon: Icons.science_outlined,
      allowTargetInteraction: true,
      actionEnabled: !_runningTest && !_saving,
      actionLabel: 'Tap Simulate or Run test in the frame.',
    ),
    GuidedTourStep(
      targetKey: _readingProgressTutorialKey,
      title: 'Wait for all 20 readings',
      description:
          'Watch the reading count and progress bar. The tutorial continues automatically when the test finishes.',
      tip: _runningTutorialSimulation
          ? 'These are practice readings; no soil sensor is needed.'
          : 'Keep the ESP32 connected. You can stop the test and try again.',
      icon: Icons.sensors_rounded,
      allowTargetInteraction: true,
      actionLabel: 'Collecting readings…',
    ),
    GuidedTourStep(
      // A large readings group would leave no room for a callout on a short
      // screen. Keep its required native button reachable at larger text sizes.
      targetKey:
          MediaQuery.sizeOf(context).height < 700 ||
              MediaQuery.sizeOf(context).width < 360 ||
              MediaQuery.textScalerOf(context).scale(14) > 18
          ? _reviewActionTutorialKey
          : _readingsReviewTutorialKey,
      title: 'Review your soil readings',
      description:
          'Check salinity, pH, moisture, nitrogen, phosphorus, and potassium. Then tap Review recommendation in the frame.',
      tip: _isSimulated
          ? 'These sample readings are for testing only.'
          : 'These are the completed average readings from your ESP32.',
      icon: Icons.fact_check_outlined,
      allowTargetInteraction: true,
      actionEnabled: _hasCompletedTutorialReading && !_runningTest && !_saving,
      actionLabel: 'Tap Review recommendation to continue.',
    ),
    GuidedTourStep(
      targetKey: _recommendationTutorialKey,
      title: 'Understand the recommendation',
      description:
          'This card shows the suggested mangrove and soil type. Check whether it is an exact match or the closest match, then tap Next.',
      tip:
          'The recommendation uses the six readings from the test you finished.',
      icon: Icons.eco_outlined,
    ),
    GuidedTourStep(
      targetKey: _saveTutorialKey,
      title: _isNavigationTutorial
          ? 'Save your first practice test'
          : 'Save your Test Soil practice test',
      description: _isSimulated
          ? 'Tap Save simulated test to finish this test and save its readings and recommendation on this phone.'
          : 'Tap Save test on this phone to finish this test and save its readings and recommendation.',
      tip: _isNavigationTutorial
          ? 'Next, we will guide you through Test Soil on the dashboard.'
          : 'Next, open Previous Tests to review your saved result and finish the tutorial.',
      icon: Icons.save_outlined,
      allowTargetInteraction: true,
      actionEnabled: _canSaveTutorialTest && !_runningTest && !_saving,
      actionLabel: 'Tap the Save button in the frame.',
    ),
  ];

  Widget _hardwareResults() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_isSimulated) ...[
        Text(
          'Simulated result',
          style: TextStyle(
            color: app.themedColor(context, app.appMutedOlive),
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (widget.area.pointId != null && !_tutorialActive)
          const Text(
            'Saving this simulation also syncs its parameters to the website for this assigned point.',
          ),
        SizedBox(height: 6),
      ],
      Text(
        'Soil test parameters',
        style: TextStyle(
          fontFamily: app.appFontSerif,
          fontSize: 17,
          fontWeight: FontWeight.w800,
        ),
      ),
      SizedBox(height: 8),
      _MetricGrid(
        parameters: [
          _Parameter('Salinity', _value(_salinityController, 'ppt')),
          _Parameter('pH', _value(_phController, '')),
          _Parameter('Moisture', _value(_moistureController, '%')),
          _Parameter('N', _value(_nitrogenController, 'mg/kg')),
          _Parameter('P', _value(_phosphorusController, 'mg/kg')),
          _Parameter('K', _value(_potassiumController, 'mg/kg')),
        ],
      ),
      SizedBox(height: 6),
      _SoilTypeCard(
        value: _soilType,
        waitingLabel: _tutorialActive && _hasCompletedTutorialReading
            ? 'Review recommendation to see the soil type.'
            : 'Waiting for ESP32 result…',
      ),
    ],
  );

  Widget _manualFields() => Column(
    children: [
      _ReadingField(
        controller: _salinityController,
        label: 'Salinity (ppt)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _phController,
        label: 'pH',
        onChanged: _resetRecommendation,
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _soilType,
          decoration: InputDecoration(labelText: 'Soil type'),
          items: const [
            DropdownMenuItem(value: 'sandy clay', child: Text('Sandy clay')),
            DropdownMenuItem(value: 'clay loam', child: Text('Clay loam')),
          ],
          onChanged: (value) => setState(() {
            _testRunId++;
            _runningTest = false;
            _soilType = value;
            _hasCheckedRecommendation = false;
            _recommendation = null;
            _recommendationMatch = null;
          }),
          validator: (value) => value == null ? 'Choose the soil type.' : null,
        ),
      ),
      _ReadingField(
        controller: _moistureController,
        label: 'Soil moisture (%)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _nitrogenController,
        label: 'Soil nitrogen (mg/kg)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _phosphorusController,
        label: 'Soil phosphorus (mg/kg)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _potassiumController,
        label: 'Soil potassium (mg/kg)',
        onChanged: _resetRecommendation,
      ),
    ],
  );

  Widget _actions(bool hardware) => Column(
    children: [
      Column(
        key: _testActionsTutorialKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(14) > 18
                      ? null
                      : hardware
                      ? 34
                      : 38,
                  child: OutlinedButton.icon(
                    key: const ValueKey('soil_run_test'),
                    onPressed:
                        _saving ||
                            _runningTest ||
                            (hardware && !_bleService.isConnected)
                        ? null
                        : _runTest,
                    icon: _runningTest
                        ? ThreeDotLoading(
                            color: app.themedColor(context, app.appLeaf),
                          )
                        : Icon(
                            Icons.science_outlined,
                            size: hardware ? 18 : 24,
                          ),
                    label: Text(
                      _runningTest
                          ? (hardware ? 'Reading…' : 'Reading soil…')
                          : 'Run test',
                      style: hardware ? TextStyle(fontSize: 12.5) : null,
                    ),
                  ),
                ),
              ),
              if (hardware) ...[
                SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(14) > 18
                        ? null
                        : 34,
                    child: OutlinedButton.icon(
                      key: const ValueKey('soil_simulate_test'),
                      onPressed:
                          _saving || _runningTest || _bleService.isTestRunning
                          ? null
                          : _simulateTest,
                      icon: Icon(Icons.play_circle_outline, size: 18),
                      label: Text('Simulate', style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (_tutorialActive && LocationService.shared.position == null) ...[
            SizedBox(height: 8),
            Text(
              'GPS is needed to check that you are within 15 meters of your practice pin.',
              style: TextStyle(
                color: app.themedColor(context, app.appMutedOlive),
              ),
            ),
            OutlinedButton.icon(
              key: const ValueKey('soil_tutorial_refresh_gps'),
              onPressed: _refreshTutorialGps,
              icon: Icon(Icons.my_location_outlined),
              label: Text('Refresh GPS'),
            ),
          ],
        ],
      ),
      if (hardware) ...[
        SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 34,
                child: OutlinedButton(
                  onPressed: _runningTest || _saving ? null : _clearTest,
                  child: Text('Clear', style: TextStyle(fontSize: 12.5)),
                ),
              ),
            ),
            if (_runningTest &&
                !_runningTutorialSimulation &&
                !_tutorialActive) ...[
              SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: OutlinedButton.icon(
                    onPressed: _stopTest,
                    icon: Icon(Icons.stop_circle_outlined, size: 18),
                    label: Text('Stop', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    ],
  );

  String _value(TextEditingController controller, String unit) {
    final value = double.tryParse(controller.text.trim());
    if (value == null) return '—';
    final text = value.toStringAsFixed(1);
    return unit.isEmpty ? text : '$text $unit';
  }
}

class _LiveReadingIndicator extends StatelessWidget {
  const _LiveReadingIndicator({
    required this.status,
    required this.completed,
    required this.total,
    this.isSimulated = false,
  });

  final String status;
  final int completed;
  final int total;
  final bool isSimulated;

  @override
  Widget build(BuildContext context) {
    final progress = total == 0
        ? 0.0
        : (completed / total).clamp(0.0, 1.0).toDouble();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appLeaf).withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: app.themedColor(context, app.appSage)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.sensors_rounded,
                color: app.themedColor(context, app.appLeaf),
              ),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  isSimulated
                      ? 'Collecting practice readings'
                      : 'Collecting live readings',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              SizedBox(width: 8),
              ThreeDotLoading(color: app.themedColor(context, app.appLeaf)),
            ],
          ),
          SizedBox(height: 8),
          Text(
            status,
            style: TextStyle(
              color: app
                  .themedColor(context, app.appBark)
                  .withValues(alpha: 0.72),
            ),
          ),
          SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 350),
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 7,
                color: app.themedColor(context, app.appLeaf),
                backgroundColor: app
                    .themedColor(context, app.appSage)
                    .withValues(alpha: 0.35),
              ),
            ),
          ),
          SizedBox(height: 6),
          Text(
            '$completed of $total samples',
            style: TextStyle(
              color: app.themedColor(context, app.appMutedOlive),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadingField extends StatelessWidget {
  const _ReadingField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
      validator: (value) {
        final reading = double.tryParse(value?.trim() ?? '');
        if (reading == null) return 'Enter a numeric reading.';
        if (!reading.isFinite) return 'Enter a finite numeric reading.';
        return null;
      },
    ),
  );
}

class _Parameter {
  const _Parameter(this.label, this.value);
  final String label;
  final String value;
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.parameters});
  final List<_Parameter> parameters;

  @override
  Widget build(BuildContext context) {
    final primaryParameters = parameters.take(3).toList();
    final nutrientParameters = parameters.skip(3).toList();

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < primaryParameters.length; index++) ...[
              Expanded(child: _MetricCard(parameter: primaryParameters[index])),
              if (index != primaryParameters.length - 1) SizedBox(width: 8),
            ],
          ],
        ),
        if (nutrientParameters.isNotEmpty) ...[
          SizedBox(height: 8),
          for (var index = 0; index < nutrientParameters.length; index++) ...[
            _NutrientMetricRow(parameter: nutrientParameters[index]),
            if (index != nutrientParameters.length - 1) SizedBox(height: 4),
          ],
        ],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.parameter});
  final _Parameter parameter;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 72),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: app.themedColor(context, app.appWhite),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: app.themedColor(context, app.appSage).withValues(alpha: 0.70),
      ),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          parameter.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: app.themedColor(context, app.appMutedOlive),
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            parameter.value,
            style: TextStyle(
              color: app.themedColor(context, app.appBark),
              fontFamily: app.appFontSerif,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}

class _NutrientMetricRow extends StatelessWidget {
  const _NutrientMetricRow({required this.parameter});

  final _Parameter parameter;

  @override
  Widget build(BuildContext context) {
    final hasReading = parameter.value != '—';
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appWhite),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: app.themedColor(context, app.appSage).withValues(alpha: 0.70),
        ),
      ),
      child: Row(
        children: [
          Text(
            parameter.label,
            style: TextStyle(
              color: app.themedColor(context, app.appBark),
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (hasReading) ...[
            SizedBox(width: 10),
            Expanded(
              child: Text(
                parameter.value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: app.themedColor(context, app.appBark),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SoilTypeCard extends StatelessWidget {
  const _SoilTypeCard({
    required this.value,
    this.waitingLabel = 'Waiting for ESP32 result…',
  });
  final String? value;
  final String waitingLabel;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: app.themedColor(context, app.appLeaf).withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Compatible soil type',
          style: TextStyle(
            color: app.themedColor(context, app.appMutedOlive),
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: 2),
        Text(
          value ?? waitingLabel,
          style: TextStyle(
            fontFamily: app.appFontSerif,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.recommendation, this.match});
  final MangroveRecommendation? recommendation;
  final MangroveMatch? match;

  @override
  Widget build(BuildContext context) {
    final isClosestMatch = match?.isExactMatch == false;
    if (recommendation == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: app.themedColor(context, app.appSand).withValues(alpha: .15),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          'No exact mangrove match was found for these parameters.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appLeaf).withValues(alpha: .09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: app.themedColor(context, app.appSage)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset(
            recommendation!.imagePath,
            height: 160,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => SizedBox(
              height: 100,
              child: Center(child: Icon(Icons.eco_outlined, size: 46)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isClosestMatch
                      ? 'Closest mangrove match'
                      : 'Best mangrove for these parameters',
                  style: TextStyle(
                    color: app.themedColor(context, app.appLeaf),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (isClosestMatch) ...[
                  SizedBox(height: 4),
                  Text(
                    'This suggestion matches ${match!.matchedParameterCount} of 6 parameters. Some readings are outside this species\u0027 reference ranges.',
                    style: TextStyle(
                      color: app.themedColor(context, app.appMutedOlive),
                    ),
                  ),
                ],
                SizedBox(height: 4),
                Text(
                  recommendation!.species,
                  style: TextStyle(
                    fontFamily: app.appFontSerif,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${isClosestMatch ? 'Soil type in reference table' : 'Compatible soil type'}: ${recommendation!.soilTypeLabel}',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
