import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'app_theme.dart' as app;
import 'models/sampling_area.dart';
import 'services/app_notifications.dart';
import 'services/field_data_store.dart';
import 'services/field_tutorial_controller.dart';
import 'services/location_service.dart';
import 'services/soil_sync_service.dart';
import 'soil_test_screen.dart';
import 'widgets/guided_tour_overlay.dart';
import 'widgets/three_dot_loading.dart';

// Keep the map focused on Malita, Davao Occidental. These bounds follow the
// geographic extent shown on the municipal base map (6°12'–6°30'N,
// 125°24'–125°42'E).
final _malitaBounds = LatLngBounds(LatLng(6.2, 125.4), LatLng(6.5, 125.7));
final _malitaCenter = LatLng(6.35, 125.55);

// World Imagery coverage is not available consistently at its highest levels.
// Level 18 still gives a detailed view for placing a sampling pin.
const _esriSatelliteMaxZoom = 18.0;
const _esriSatelliteMaxNativeZoom = 18;

class NavigationScreen extends StatefulWidget {
  const NavigationScreen({super.key, this.tutorial, this.ownerEmail});

  final FieldTutorialController? tutorial;
  final String? ownerEmail;

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  static const _testRadiusMeters = 15.0;

  final _locationService = LocationService.shared;
  StreamSubscription<SamplingPointUpdate>? _assignmentSubscription;
  StreamSubscription<void>? _savedTestsSubscription;
  List<SamplingArea> _areas = [];
  String? _selectedAreaId;
  Position? _position;
  String _gpsStatus = 'Checking GPS access...';
  bool _loadingAreas = true;
  bool _allAssignedPointsCompleted = false;
  bool _useOfflineMap = false;
  bool _wasWithinTestArea = false;
  String? _lastTestedAreaId;
  final _navigationMapKey = GlobalKey();
  final _pinMapTutorialKey = GlobalKey();
  final _savePinTutorialKey = GlobalKey();
  final _arrivalTutorialKey = GlobalKey();
  final _startTestTutorialKey = GlobalKey();
  bool _arrivalExplained = false;
  bool _useEagerLayout = false;
  bool _hasDraftPin = false;
  final _arrivalNoticeOwner = Object();
  bool _savingTemporaryPin = false;

  bool get _hasCompletedSelectedArea => _lastTestedAreaId == _selectedAreaId;
  bool get _showTutorialPinPicker =>
      widget.tutorial?.isActive == true &&
      (widget.tutorial!.stage == FieldTutorialStage.pinLocation ||
          widget.tutorial!.stage == FieldTutorialStage.savePin);
  bool get _showPinPicker =>
      (_areas.isEmpty && !_allAssignedPointsCompleted) ||
      _showTutorialPinPicker ||
      _hasDraftPin;
  bool get _tutorialAllowsTest {
    final tutorial = widget.tutorial;
    return tutorial?.isActive != true ||
        (tutorial!.stage == FieldTutorialStage.startNavigationTest &&
            tutorial.practiceArea?.id == _selectedAreaId &&
            _arrivalExplained);
  }

  int get _temporaryAreaCount =>
      _areas.where((area) => area.id.startsWith('temporary_')).length;

  SamplingArea? get _selectedArea {
    for (final area in _areas) {
      if (area.id == _selectedAreaId) return area;
    }
    return null;
  }

  double? get _distanceMeters {
    final area = _selectedArea;
    final position = _position;
    if (area == null || position == null) return null;
    return Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      area.latitude,
      area.longitude,
    );
  }

  bool get _isWithinTestArea =>
      _distanceMeters != null && _distanceMeters! <= _testRadiusMeters;

  @override
  void initState() {
    super.initState();
    _useEagerLayout = widget.tutorial?.isActive == true;
    if (widget.tutorial?.stage == FieldTutorialStage.savePin) {
      // A draft pin belongs to the map widget. Place it again after reopening.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.tutorial?.stage == FieldTutorialStage.savePin) {
          widget.tutorial!.advanceTo(FieldTutorialStage.pinLocation);
        }
      });
    }
    widget.tutorial?.addListener(_handleTutorialUpdate);
    unawaited(_loadAreas());
    _assignmentSubscription = FieldDataStore.samplingPointUpdates.listen((
      update,
    ) {
      if (update.ownerEmail == widget.ownerEmail?.trim().toLowerCase()) {
        unawaited(_loadAreas());
      }
    });
    _savedTestsSubscription = FieldDataStore.testsSaved.listen(
      (_) => unawaited(_loadAreas()),
    );
    unawaited(SoilSyncService.shared.syncNow());
    _locationService.addListener(_handleLocationUpdate);
    _handleLocationUpdate();
    unawaited(_locationService.startAutomaticTracking());
  }

  @override
  void didUpdateWidget(covariant NavigationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tutorial != widget.tutorial) {
      oldWidget.tutorial?.removeListener(_handleTutorialUpdate);
      widget.tutorial?.addListener(_handleTutorialUpdate);
    }
    if (widget.tutorial?.isActive == true) _useEagerLayout = true;
  }

  void _handleTutorialUpdate() {
    if (!mounted) return;
    setState(() {
      if (widget.tutorial?.isActive == true) _useEagerLayout = true;
    });
  }

  void _handlePinPlaced() {
    setState(() => _hasDraftPin = true);
    if (widget.tutorial?.stage == FieldTutorialStage.pinLocation) {
      widget.tutorial!.advanceTo(FieldTutorialStage.savePin);
    }
  }

  @override
  void dispose() {
    unawaited(_assignmentSubscription?.cancel());
    unawaited(_savedTestsSubscription?.cancel());
    widget.tutorial?.removeListener(_handleTutorialUpdate);
    _locationService.removeListener(_handleLocationUpdate);
    super.dispose();
  }

  Future<void> _loadAreas() async {
    final areas = await FieldDataStore.loadAreas(ownerEmail: widget.ownerEmail);
    final allAssignedPointsCompleted =
        await FieldDataStore.allAssignedAreasCompleted(
          ownerEmail: widget.ownerEmail,
        );
    if (!mounted) return;
    setState(() {
      _areas = areas;
      _allAssignedPointsCompleted = allAssignedPointsCompleted;
      final practiceArea = widget.tutorial?.practiceArea;
      _selectedAreaId = areas.any((area) => area.id == _selectedAreaId)
          ? _selectedAreaId
          : areas.any((area) => area.id == practiceArea?.id)
          ? practiceArea!.id
          : areas.isEmpty
          ? null
          : areas.first.id;
      _loadingAreas = false;
    });
    if (widget.tutorial?.isActive == true &&
        widget.tutorial!.stage == FieldTutorialStage.startNavigationTest &&
        !areas.any((area) => area.id == widget.tutorial!.practiceArea?.id)) {
      widget.tutorial!.advanceTo(FieldTutorialStage.pinLocation);
    }
    _handleLocationUpdate();
  }

  void _handleLocationUpdate() {
    if (!mounted) return;
    final position = _locationService.position;
    final area = _selectedArea;
    final distance = position == null || area == null
        ? double.infinity
        : Geolocator.distanceBetween(
            position.latitude,
            position.longitude,
            area.latitude,
            area.longitude,
          );
    final isNowWithinTestArea = distance <= _testRadiusMeters;
    final hasJustArrived = isNowWithinTestArea && !_wasWithinTestArea;
    setState(() {
      _position = position;
      _gpsStatus = _locationService.status;
      _wasWithinTestArea = isNowWithinTestArea;
    });
    if (!isNowWithinTestArea) {
      AppNotifications.dismissOwner(context, _arrivalNoticeOwner);
    }
    if (hasJustArrived &&
        !_savingTemporaryPin &&
        widget.tutorial?.isActive != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        AppNotifications.show(
          context,
          message: 'You are inside the 15 m sampling area.',
          owner: _arrivalNoticeOwner,
          shouldShow: () =>
              mounted &&
              _isWithinTestArea &&
              !_savingTemporaryPin &&
              widget.tutorial?.isActive != true &&
              ModalRoute.of(context)?.isCurrent == true,
        );
      });
    }
  }

  Future<void> _saveTemporaryArea(double latitude, double longitude) async {
    final timestamp = DateTime.now();
    final area = SamplingArea(
      id: 'temporary_${timestamp.microsecondsSinceEpoch}',
      name: 'Temporary area ${timestamp.day}/${timestamp.month}',
      latitude: latitude,
      longitude: longitude,
    );
    _savingTemporaryPin = true;
    try {
      await FieldDataStore.saveTemporaryArea(area);
      if (!mounted) return;
      setState(() {
        _areas = [..._areas, area];
        _selectedAreaId = area.id;
        _wasWithinTestArea = false;
        _lastTestedAreaId = null;
        _hasDraftPin = false;
      });
      if (widget.tutorial?.stage == FieldTutorialStage.savePin) {
        _arrivalExplained = false;
        widget.tutorial!.setPracticeArea(area);
        widget.tutorial!.advanceTo(FieldTutorialStage.startNavigationTest);
      }
      await _showPinSavedLoading();
      if (!mounted) return;
      if (widget.tutorial?.isActive != true) {
        _showTemporaryPinNotification();
        // GPS may have reported arrival while the saving dialog was open.
        // Check again only after the saved-pin message enters the queue.
        _savingTemporaryPin = false;
        _wasWithinTestArea = false;
        _handleLocationUpdate();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _openNavigationMap(),
        );
      }
    } finally {
      _savingTemporaryPin = false;
    }
  }

  Future<void> _showPinSavedLoading() async {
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
                    Icons.add_location_alt_rounded,
                    color: app.themedColor(context, app.appLeaf),
                    size: 26,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Saving sampling pin',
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
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted && navigator.canPop()) navigator.pop();
  }

  void _showTemporaryPinNotification() {
    AppNotifications.show(
      context,
      message: 'Temporary sampling pin saved. You can now navigate to it.',
      owner: this,
      shouldShow: () => mounted && widget.tutorial?.isActive != true,
    );
  }

  void _openNavigationMap() {
    final mapContext = _navigationMapKey.currentContext;
    if (mapContext == null) return;
    Scrollable.ensureVisible(
      mapContext,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      alignment: 0.08,
    );
  }

  Future<void> _openTest() async {
    final area = _selectedArea;
    if (area == null || _hasCompletedSelectedArea || !_tutorialAllowsTest) {
      return;
    }
    if (!_isWithinTestArea) {
      AppNotifications.show(
        context,
        message: _position == null
            ? 'Wait for your GPS position before starting a soil test.'
            : 'Move inside the 15-meter area before starting a soil test.',
        owner: this,
        shouldShow: () => mounted,
      );
      return;
    }

    AppNotifications.dismissOwner(context, _arrivalNoticeOwner);
    AppNotifications.dismissOwner(context, this);

    final tutorial = widget.tutorial;
    final isTutorialTest =
        tutorial?.isActive == true &&
        tutorial!.stage == FieldTutorialStage.startNavigationTest;
    if (isTutorialTest) {
      tutorial.advanceTo(FieldTutorialStage.navigationReadings);
    }

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SoilTestScreen(
          area: area,
          isTemporaryHardwareTest: true,
          tutorial: tutorial,
        ),
      ),
    );
    if (!mounted) return;
    if (completed != true) {
      if (isTutorialTest && tutorial.isActive) {
        tutorial.advanceTo(FieldTutorialStage.startNavigationTest);
      }
      return;
    }
    await _loadAreas();
    if (!mounted) return;
    setState(() => _lastTestedAreaId = area.id);
    if (isTutorialTest && tutorial.stage == FieldTutorialStage.openTestSoil) {
      Navigator.of(context).pop(true);
    }
  }

  void _resetTest() => setState(() => _lastTestedAreaId = null);

  int? get _tutorialStepIndex {
    final tutorial = widget.tutorial;
    if (tutorial == null || !tutorial.isActive) return null;
    switch (tutorial.stage) {
      case FieldTutorialStage.pinLocation:
        return 0;
      case FieldTutorialStage.savePin:
        return 1;
      case FieldTutorialStage.startNavigationTest:
        return _arrivalExplained ? 3 : 2;
      default:
        return null;
    }
  }

  List<GuidedTourStep> get _tutorialSteps => [
    GuidedTourStep(
      targetKey: _pinMapTutorialKey,
      title: 'Place your practice pin',
      description: _position == null
          ? 'This is for testing only. Wait for your GPS location, then tap the highlighted map to pin a location. Use Refresh GPS on the map if you need to retry.'
          : 'This is for testing only. Tap the highlighted map to pin a location near the blue marker showing your position.',
      icon: Icons.add_location_alt_outlined,
      tip:
          'Suggestion: choose a location near you so you are within 15 meters of the pin. You cannot start a soil test outside the 15-meter area.',
      actionLabel: _position == null
          ? 'Waiting for GPS. Tap Refresh GPS to retry.'
          : 'Tap the map to place your practice pin.',
      allowTargetInteraction: true,
    ),
    GuidedTourStep(
      targetKey: _savePinTutorialKey,
      title: 'Save your practice pin',
      description:
          'Tap Save pin and navigate to keep this location and continue to your first soil test.',
      icon: Icons.save_alt_rounded,
      tip:
          'Your practice pin is saved on this phone, so you can navigate to it without internet.',
      actionLabel: 'Tap Save pin and navigate to continue.',
      allowTargetInteraction: true,
    ),
    GuidedTourStep(
      targetKey: _arrivalTutorialKey,
      title: 'Check the 15-meter area',
      description:
          'This arrival check shows your distance from the pin. You can start a soil test only when GPS confirms you are within 15 meters.',
      icon: Icons.my_location_rounded,
      tip: _position == null
          ? 'GPS updates automatically. Wait for your position before starting the test.'
          : _isWithinTestArea
          ? 'You are inside the sampling area. Tap Next to start your first test.'
          : 'Move closer to your practice pin. GPS updates your distance automatically.',
    ),
    GuidedTourStep(
      targetKey: _startTestTutorialKey,
      title: 'Complete your first soil test',
      description:
          'Tap Start soil test when you are inside the 15-meter area. We will guide you through getting readings, checking the recommendation, and saving your result.',
      icon: Icons.science_outlined,
      tip:
          'You can use Simulate on the next screen to practice with sample readings for testing only.',
      actionLabel: _position == null
          ? 'Waiting for GPS to confirm your position.'
          : !_isWithinTestArea
          ? 'Move within 15 meters of the pin to unlock Start soil test.'
          : 'Tap Start soil test to continue.',
      allowTargetInteraction: true,
      actionEnabled:
          !_hasCompletedSelectedArea &&
          _isWithinTestArea &&
          _tutorialAllowsTest,
    ),
  ];

  Future<void> _clearTemporaryAreas() async {
    if (_temporaryAreaCount == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete temporary pins?'),
        content: Text(
          'This removes all temporary sampling pins from this phone. Website-assigned areas and saved test records are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Delete pins'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await FieldDataStore.clearTemporaryAreas();
    } on Object {
      if (!mounted) return;
      AppNotifications.show(
        context,
        message: 'Could not delete these pins. Please try again.',
        owner: this,
        shouldShow: () => mounted,
      );
      return;
    }
    if (!mounted) return;
    final remainingAreas = _areas
        .where((area) => !area.id.startsWith('temporary_'))
        .toList();
    setState(() {
      _areas = remainingAreas;
      _selectedAreaId = remainingAreas.isEmpty ? null : remainingAreas.first.id;
      _lastTestedAreaId = null;
      _wasWithinTestArea = false;
    });
    _handleLocationUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final area = _selectedArea;
    final tutorialStepIndex = _tutorialStepIndex;
    final showTutorial = tutorialStepIndex != null && !_loadingAreas;
    final distance = _distanceMeters;
    final bearing = area == null || _position == null
        ? null
        : _bearingDegrees(_position!, area);

    final content = <Widget>[
      if (widget.tutorial?.isActive != true) ...[
        if (_areas.isNotEmpty) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey(_selectedAreaId),
            initialValue: _selectedAreaId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Sampling point'),
            items: _areas
                .map(
                  (area) => DropdownMenuItem(
                    value: area.id,
                    child: Text(area.name, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (value) {
              setState(() {
                _selectedAreaId = value;
                _wasWithinTestArea = false;
              });
              _handleLocationUpdate();
            },
          ),
        ],
        const SizedBox(height: 12),
      ],
      if (_loadingAreas)
        Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_allAssignedPointsCompleted && _areas.isEmpty)
        const _AllSamplingPointsCompleted()
      else if (_showPinPicker)
        _LeafletTemporaryAreaPicker(
          key: const ValueKey('tutorial-pin-picker'),
          position: _position,
          gpsStatus: _gpsStatus,
          onSave: _saveTemporaryArea,
          onPinPlaced: _handlePinPlaced,
          mapTutorialKey: _pinMapTutorialKey,
          saveTutorialKey: _savePinTutorialKey,
          onRefreshGps: () => unawaited(_locationService.refresh()),
        )
      else ...[
        Text(
          'Use the satellite map to reach the active sampling point, then test inside the 15 m zone.',
          style: TextStyle(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.66),
            height: 1.3,
          ),
        ),
        SizedBox(height: 12),
        KeyedSubtree(
          key: _navigationMapKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SectionTitle(
                title: _useOfflineMap
                    ? 'Offline navigation map'
                    : 'Satellite navigation map',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use offline map'),
                subtitle: const Text('Navigate with GPS and saved coordinates'),
                value: _useOfflineMap,
                onChanged: (value) => setState(() => _useOfflineMap = value),
              ),
              SizedBox(height: 8),
              if (_useOfflineMap)
                _OfflineProximityMap(
                  area: area!,
                  position: _position,
                  distanceMeters: distance,
                  withinTestArea: _isWithinTestArea,
                )
              else
                _SatelliteProximityMap(
                  area: area!,
                  position: _position,
                  distanceMeters: distance,
                  withinTestArea: _isWithinTestArea,
                ),
            ],
          ),
        ),
        if (_temporaryAreaCount > 0) ...[
          SizedBox(height: 12),
          const Divider(height: 1),
          SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: widget.tutorial?.isActive == true
                  ? null
                  : _clearTemporaryAreas,
              icon: Icon(Icons.delete_outline_rounded, size: 20),
              label: Text('Delete pins'),
              style: FilledButton.styleFrom(
                backgroundColor: app.themedColor(context, app.appDanger),
                foregroundColor: app.themedColor(context, app.appPaper),
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                textStyle: const TextStyle(
                  fontFamily: app.appFontSans,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        ],
      ],
      if (area != null && !_showPinPicker) ...[
        SizedBox(height: 12),
        Text(
          'Arrival check',
          style: TextStyle(
            color: app.themedColor(context, app.appBark),
            fontFamily: app.appFontSerif,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 8),
        KeyedSubtree(
          key: _arrivalTutorialKey,
          child: _ArrivalCard(
            distanceMeters: distance,
            bearingDegrees: bearing,
            withinTestArea: _isWithinTestArea,
          ),
        ),
        SizedBox(height: 8),
        SizedBox(
          key: _startTestTutorialKey,
          height: 40,
          child: FilledButton.icon(
            key: const ValueKey('navigation-start-soil-test'),
            onPressed:
                !_hasCompletedSelectedArea &&
                    _isWithinTestArea &&
                    _tutorialAllowsTest
                ? _openTest
                : null,
            icon: Icon(Icons.science_outlined, size: 18),
            label: Text(
              _hasCompletedSelectedArea
                  ? 'Test saved — reset to test again'
                  : _selectedArea == null
                  ? 'Choose a sampling point first'
                  : 'Start soil test',
            ),
          ),
        ),
        if (_hasCompletedSelectedArea) ...[
          SizedBox(height: 8),
          SizedBox(
            height: 38,
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _resetTest,
              icon: Icon(Icons.restart_alt_rounded, size: 17),
              label: Text('Reset test for this pin'),
            ),
          ),
        ],
        SizedBox(height: 8),
        Text(
          'Pinned and website-assigned areas are saved on this phone, so you can navigate and test without internet.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.62),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
      ],
    ];

    return Stack(
      children: [
        Scaffold(
          backgroundColor: app.themedColor(context, app.appPaper),
          appBar: AppBar(
            title: Text('Sampling Navigation'),
            actions: [
              IconButton(
                tooltip: 'Refresh website points',
                icon: const Icon(Icons.sync),
                onPressed: () async {
                  await SoilSyncService.shared.syncNow();
                  if (mounted) await _loadAreas();
                },
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            // Mount all tour targets and retain this layout after skipping so
            // the user's unsaved pin and scroll position remain available.
            child: _useEagerLayout
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: content,
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: content,
                  ),
          ),
        ),
        if (showTutorial)
          Positioned.fill(
            child: GuidedTourOverlay(
              key: ValueKey(widget.tutorial!.stage),
              steps: _tutorialSteps,
              initialStepIndex: tutorialStepIndex,
              allowBack: false,
              onStepChanged: (index) {
                if (index == 3) setState(() => _arrivalExplained = true);
              },
              onFinish: widget.tutorial!.skip,
              onSkip: widget.tutorial!.skip,
            ),
          ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: TextStyle(
      color: app.themedColor(context, app.appBark),
      fontFamily: app.appFontSerif,
      fontSize: 18,
      fontWeight: FontWeight.w800,
    ),
  );
}

class _AllSamplingPointsCompleted extends StatelessWidget {
  const _AllSamplingPointsCompleted();

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Icon(
            Icons.task_alt_rounded,
            color: app.themedColor(context, app.appLeaf),
            size: 28,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'All sampling points completed',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MapFrame extends StatelessWidget {
  const _MapFrame({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    decoration: BoxDecoration(
      color: app.themedColor(context, app.appPaper),
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: app.themedColor(context, app.appLeaf).withValues(alpha: 0.12),
          blurRadius: 16,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    foregroundDecoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: app.themedColor(context, app.appLeaf),
        width: 1.8,
      ),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(1.8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14.2),
                    border: Border.all(
                      color: app
                          .themedColor(context, app.appPaper)
                          .withValues(alpha: 0.75),
                      width: 0.8,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LeafletTemporaryAreaPicker extends StatefulWidget {
  const _LeafletTemporaryAreaPicker({
    super.key,
    required this.position,
    required this.gpsStatus,
    required this.onSave,
    this.onPinPlaced,
    this.mapTutorialKey,
    this.saveTutorialKey,
    this.onRefreshGps,
  });

  final Position? position;
  final String gpsStatus;
  final Future<void> Function(double latitude, double longitude) onSave;
  final VoidCallback? onPinPlaced;
  final GlobalKey? mapTutorialKey;
  final GlobalKey? saveTutorialKey;
  final VoidCallback? onRefreshGps;

  @override
  State<_LeafletTemporaryAreaPicker> createState() =>
      _LeafletTemporaryAreaPickerState();
}

class _LeafletTemporaryAreaPickerState
    extends State<_LeafletTemporaryAreaPicker> {
  final _mapController = MapController();
  LatLng? _pin;
  bool _saving = false;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _LeafletTemporaryAreaPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position == null && widget.position != null) {
      _moveToCurrentLocation();
    }
  }

  void _moveToCurrentLocation() {
    final position = widget.position;
    if (position == null) return;
    _mapController.move(
      LatLng(position.latitude, position.longitude),
      _esriSatelliteMaxZoom,
    );
  }

  Future<void> _save() async {
    final pin = _pin;
    if (pin == null || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(pin.latitude, pin.longitude);
    } catch (_) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        message: 'Could not save this pin. Please try again.',
        owner: this,
        shouldShow: () => mounted,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final position = widget.position;
    final pin = _pin;
    final isReady = position != null;
    final initialTarget = position == null
        ? _malitaCenter
        : LatLng(position.latitude, position.longitude);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _MapFrame(
          key: widget.mapTutorialKey,
          height: 300,
          child: Stack(
            children: [
              Positioned.fill(
                child: FlutterMap(
                  key: const ValueKey('temporary-pin-map'),
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: initialTarget,
                    initialZoom: isReady ? _esriSatelliteMaxZoom : 6,
                    maxZoom: _esriSatelliteMaxZoom,
                    cameraConstraint: CameraConstraint.contain(
                      bounds: _malitaBounds,
                    ),
                    onMapReady: _moveToCurrentLocation,
                    onTap: isReady && !_saving
                        ? (_, location) {
                            setState(() => _pin = location);
                            widget.onPinPlaced?.call();
                          }
                        : null,
                  ),
                  children: [
                    // Esri ArcGIS World Imagery supplies the satellite tiles
                    // displayed by the flutter_map library.
                    TileLayer(
                      urlTemplate:
                          'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                      userAgentPackageName: 'com.example.projectm',
                      tileBounds: _malitaBounds,
                      maxZoom: _esriSatelliteMaxZoom,
                      maxNativeZoom: _esriSatelliteMaxNativeZoom,
                    ),
                    MarkerLayer(
                      markers: [
                        if (position != null)
                          Marker(
                            point: LatLng(
                              position.latitude,
                              position.longitude,
                            ),
                            width: 116,
                            height: 116,
                            alignment: const Alignment(0, 0.7),
                            child: const _CurrentLocationMarker(),
                          ),
                        if (pin != null)
                          Marker(
                            key: ValueKey(
                              'temporary-pin-${pin.latitude}-${pin.longitude}',
                            ),
                            point: pin,
                            width: 72,
                            height: 100,
                            alignment: Alignment.bottomCenter,
                            child: _TemporarySamplingPin(
                              key: ValueKey(
                                'temporary-pin-animation-${pin.latitude}-${pin.longitude}',
                              ),
                            ),
                          ),
                      ],
                    ),
                    RichAttributionWidget(
                      attributions: const [
                        TextSourceAttribution(
                          'Esri, Maxar, Earthstar Geographics',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 12,
                left: 12,
                child: _MapChip(
                  icon: Icons.map_outlined,
                  label: 'SATELLITE / ESRI',
                  color: app.themedColor(context, app.appBark),
                ),
              ),
              if (!isReady)
                Center(
                  child: _MapStatusLabel(
                    icon: Icons.location_searching_rounded,
                    label: widget.gpsStatus,
                  ),
                ),
              if (!isReady && widget.onRefreshGps != null)
                Positioned(
                  right: 12,
                  bottom: 36,
                  child: FilledButton.icon(
                    onPressed: widget.onRefreshGps,
                    icon: Icon(Icons.refresh_rounded, size: 18),
                    label: Text('Refresh GPS'),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: 12),
        if (pin != null)
          Text(
            'Pin: ${pin.latitude.toStringAsFixed(6)}, ${pin.longitude.toStringAsFixed(6)}',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        if (pin != null) SizedBox(height: 8),
        SizedBox(
          key: widget.saveTutorialKey,
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('save-temporary-pin'),
            onPressed: pin == null || _saving ? null : _save,
            icon: _saving
                ? SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      color: app.themedColor(context, app.appPaper),
                      strokeWidth: 2,
                    ),
                  )
                : Icon(Icons.save_alt_rounded),
            label: Text(_saving ? 'Saving pin...' : 'Save pin and navigate'),
          ),
        ),
        if (pin == null) ...[
          SizedBox(height: 12),
          const _SectionTitle(title: 'Your GPS location'),
          SizedBox(height: 8),
          _GpsCard(position: position, status: widget.gpsStatus),
        ],
      ],
    );
  }
}

class _CurrentLocationMarker extends StatelessWidget {
  const _CurrentLocationMarker();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 116,
    height: 116,
    child: Stack(
      alignment: Alignment.bottomCenter,
      children: [
        const Positioned.fill(
          child: CustomPaint(painter: _LocationAccuracyConePainter()),
        ),
        Positioned(
          bottom: 1,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF0863B9),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 4),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 10,
                  offset: Offset(0, 5),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _LocationAccuracyConePainter extends CustomPainter {
  const _LocationAccuracyConePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width / 2, size.height - 20);
    final cone = Path()
      ..moveTo(origin.dx, origin.dy)
      ..quadraticBezierTo(size.width * 0.35, size.height * 0.25, 0, 0)
      ..lineTo(size.width, 0)
      ..quadraticBezierTo(
        size.width * 0.65,
        size.height * 0.25,
        origin.dx,
        origin.dy,
      )
      ..close();
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x08FFFFFF), Color(0x553A8BD0)],
      ).createShader(Offset.zero & size);
    canvas.drawPath(cone, paint);
  }

  @override
  bool shouldRepaint(covariant _LocationAccuracyConePainter oldDelegate) =>
      false;
}

class _TemporarySamplingPin extends StatelessWidget {
  const _TemporarySamplingPin({super.key});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.65, end: 1),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
      builder: (context, scale, child) => Transform.translate(
        offset: Offset(0, -18 * (1 - scale)),
        child: Transform.scale(scale: scale, child: child),
      ),
      child: const SizedBox(
        width: 72,
        height: 100,
        child: CustomPaint(painter: _RedPushpinPainter()),
      ),
    );
  }
}

class _RedPushpinPainter extends CustomPainter {
  const _RedPushpinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final headCenter = Offset(centerX, 32);
    final headRadius = 27.0;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(centerX, 96), width: 28, height: 8),
      Paint()..color = const Color(0x33000000),
    );

    final stem = Path()
      ..moveTo(centerX - 7, 48)
      ..lineTo(centerX + 7, 48)
      ..lineTo(centerX + 4, 89)
      ..quadraticBezierTo(centerX + 3, 97, centerX, 97)
      ..quadraticBezierTo(centerX - 4, 97, centerX - 4, 89)
      ..close();
    canvas.drawPath(
      stem,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFB7B7B7), Color(0xFFE0E0E0), Color(0xFF9E9E9E)],
          stops: [0, 0.48, 1],
        ).createShader(Rect.fromLTWH(centerX - 7, 48, 14, 49)),
    );
    final stemHighlight = Path()
      ..moveTo(centerX - 2, 69)
      ..lineTo(centerX, 69)
      ..lineTo(centerX + 1, 88)
      ..quadraticBezierTo(centerX + 1, 92, centerX - 1, 92)
      ..close();
    canvas.drawPath(
      stemHighlight,
      Paint()..color = const Color(0x66FFFFFF),
    );

    final headRect = Rect.fromCircle(center: headCenter, radius: headRadius);
    canvas.drawCircle(
      headCenter,
      headRadius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.48),
          radius: 1.2,
          colors: [Color(0xFFFF6961), Color(0xFFE9363A), Color(0xFFB92732)],
          stops: [0, 0.68, 1],
        ).createShader(headRect),
    );
    final highlight = Path()
      ..moveTo(centerX - 22, 25)
      ..quadraticBezierTo(centerX - 17, 10, centerX - 2, 7)
      ..lineTo(centerX - 1, 7)
      ..quadraticBezierTo(centerX + 1, 7, centerX + 1, 10)
      ..lineTo(centerX + 1, 15)
      ..quadraticBezierTo(centerX + 1, 18, centerX - 2, 18)
      ..quadraticBezierTo(centerX - 12, 20, centerX - 17, 28)
      ..quadraticBezierTo(centerX - 19, 31, centerX - 22, 29)
      ..quadraticBezierTo(centerX - 24, 28, centerX - 22, 25)
      ..close();
    canvas.drawPath(
      highlight,
      Paint()..color = const Color(0x66FF9A7F),
    );
  }

  @override
  bool shouldRepaint(covariant _RedPushpinPainter oldDelegate) => false;
}

class _TemporaryAreaPicker extends StatefulWidget {
  const _TemporaryAreaPicker({
    required this.position,
    required this.gpsStatus,
    required this.onSave,
  });

  final Position? position;
  final String gpsStatus;
  final Future<void> Function(double latitude, double longitude) onSave;

  @override
  State<_TemporaryAreaPicker> createState() => _TemporaryAreaPickerState();
}

class _TemporaryAreaPickerState extends State<_TemporaryAreaPicker> {
  _MapPoint? _pin;
  bool _saving = false;

  void _dropPin(Offset tapPosition, Size size) {
    final position = widget.position;
    if (position == null) return;
    final metersToPixels = _pinMapMetersToPixels(size);
    final eastMeters = (tapPosition.dx - size.width / 2) / metersToPixels;
    final northMeters = -(tapPosition.dy - size.height / 2) / metersToPixels;
    final latitude = position.latitude + northMeters / 111320;
    final longitude =
        position.longitude +
        eastMeters / (111320 * math.cos(position.latitude * math.pi / 180));
    setState(() => _pin = _MapPoint(latitude, longitude));
  }

  Future<void> _save() async {
    final pin = _pin;
    if (pin == null || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(pin.latitude, pin.longitude);
    } catch (_) {
      if (!mounted) return;
      AppNotifications.show(
        context,
        message: 'Could not save this pin. Please try again.',
        owner: this,
        shouldShow: () => mounted,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = _pin;
    final hasGps = widget.position != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Drop a temporary sampling pin',
          style: TextStyle(
            color: app.themedColor(context, app.appBark),
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        SizedBox(height: 8),
        Text(
          hasGps
              ? 'Tap the offline map to place a pin. You can navigate and test this area immediately.'
              : 'Waiting for GPS before you can place a pin.',
          style: TextStyle(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.66),
            height: 1.3,
          ),
        ),
        SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, 250);
            return _MapFrame(
              height: size.height,
              child: GestureDetector(
                key: const ValueKey('offline-temporary-pin-map'),
                behavior: HitTestBehavior.opaque,
                onTapDown: hasGps && !_saving
                    ? (details) => _dropPin(details.localPosition, size)
                    : null,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _PinDropMapPainter(
                          position: widget.position,
                          pin: pin,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 12,
                      child: _MapChip(
                        icon: Icons.touch_app_outlined,
                        label: 'TAP TO DROP PIN',
                        color: app.themedColor(context, app.appBark),
                      ),
                    ),
                    if (!hasGps)
                      Center(
                        child: _MapStatusLabel(
                          icon: Icons.location_searching_rounded,
                          label: widget.gpsStatus,
                        ),
                      )
                    else if (pin == null)
                      Center(
                        child: _MapStatusLabel(
                          icon: Icons.add_location_alt_rounded,
                          label: 'Tap anywhere to place your sampling pin',
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        SizedBox(height: 12),
        if (pin != null)
          Text(
            'Pin: ${pin.latitude.toStringAsFixed(6)}, ${pin.longitude.toStringAsFixed(6)}',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        if (pin != null) SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: pin == null || _saving ? null : _save,
            icon: _saving
                ? SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      color: app.themedColor(context, app.appPaper),
                      strokeWidth: 2,
                    ),
                  )
                : Icon(Icons.save_alt_rounded),
            label: Text(_saving ? 'Saving pin...' : 'Save pin and navigate'),
          ),
        ),
      ],
    );
  }
}

class _MapStatusLabel extends StatelessWidget {
  const _MapStatusLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: app.themedColor(context, app.appLeaf), size: 19),
          SizedBox(width: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 210),
            child: Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    ),
  );
}

class _MapPoint {
  const _MapPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;
}

double _pinMapMetersToPixels(Size size) =>
    math.min((size.width - 32) / 100, (size.height - 32) / 100);

class _PinDropMapPainter extends CustomPainter {
  const _PinDropMapPainter({required this.position, required this.pin});

  final Position? position;
  final _MapPoint? pin;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE6ECE5),
    );
    final gridPaint = Paint()
      ..color = const Color(0x4496A99B)
      ..strokeWidth = 1;
    final step = _pinMapMetersToPixels(size) * 10;
    for (var x = size.width / 2 % step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = size.height / 2 % step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final current = Offset(size.width / 2, size.height / 2);
    if (position != null) {
      canvas.drawCircle(current, 24, Paint()..color = const Color(0x332878D4));
      canvas.drawCircle(current, 12, Paint()..color = Colors.white);
      canvas.drawCircle(current, 8, Paint()..color = const Color(0xFF2878D4));
    }

    final selectedPin = pin;
    if (selectedPin == null || position == null) return;
    final metersToPixels = _pinMapMetersToPixels(size);
    final east =
        Geolocator.distanceBetween(
          position!.latitude,
          position!.longitude,
          position!.latitude,
          selectedPin.longitude,
        ) *
        (selectedPin.longitude >= position!.longitude ? 1 : -1);
    final north =
        Geolocator.distanceBetween(
          position!.latitude,
          position!.longitude,
          selectedPin.latitude,
          position!.longitude,
        ) *
        (selectedPin.latitude >= position!.latitude ? 1 : -1);
    final point = Offset(
      (current.dx + east * metersToPixels)
          .clamp(18, size.width - 18)
          .toDouble(),
      (current.dy - north * metersToPixels)
          .clamp(18, size.height - 18)
          .toDouble(),
    );
    final pinPaint = Paint()..color = const Color(0xFFD94B3D);
    canvas.drawCircle(point, 13, Paint()..color = Colors.white);
    canvas.drawCircle(point, 10, pinPaint);
    canvas.drawCircle(point, 4, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _PinDropMapPainter oldDelegate) =>
      oldDelegate.position?.latitude != position?.latitude ||
      oldDelegate.position?.longitude != position?.longitude ||
      oldDelegate.pin?.latitude != pin?.latitude ||
      oldDelegate.pin?.longitude != pin?.longitude;
}

/// Satellite navigation map rendered with flutter_map and Esri ArcGIS imagery.
/// Shows the saved sampling point and GPS position supplied by LocationService
/// using the geolocator library.
class _SatelliteProximityMap extends StatefulWidget {
  const _SatelliteProximityMap({
    required this.area,
    required this.position,
    required this.distanceMeters,
    required this.withinTestArea,
  });

  final SamplingArea area;
  final Position? position;
  final double? distanceMeters;
  final bool withinTestArea;

  @override
  State<_SatelliteProximityMap> createState() => _SatelliteProximityMapState();
}

class _SatelliteProximityMapState extends State<_SatelliteProximityMap> {
  final _mapController = MapController();
  bool _mapReady = false;

  @override
  void dispose() {
    _mapReady = false;
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _SatelliteProximityMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_mapReady &&
        (oldWidget.area.id != widget.area.id ||
            oldWidget.position?.latitude != widget.position?.latitude ||
            oldWidget.position?.longitude != widget.position?.longitude)) {
      _fitTargetAndLocation();
    }
  }

  void _fitTargetAndLocation() {
    if (!_mapReady) return;
    final target = LatLng(widget.area.latitude, widget.area.longitude);
    final position = widget.position;
    if (position == null) {
      _mapController.move(target, _esriSatelliteMaxZoom);
      return;
    }
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: [target, LatLng(position.latitude, position.longitude)],
        padding: const EdgeInsets.fromLTRB(54, 70, 54, 86),
        maxZoom: _esriSatelliteMaxZoom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final target = LatLng(widget.area.latitude, widget.area.longitude);
    final position = widget.position;
    final color = widget.withinTestArea
        ? app.themedColor(context, app.appLeaf)
        : const Color(0xFF4E9A68);
    final status = position == null
        ? 'Searching for your current location…'
        : widget.withinTestArea
        ? 'Arrival confirmed — inside the 15 m circle'
        : '${widget.distanceMeters!.toStringAsFixed(1)} m from the sampling point';

    return _MapFrame(
      height: 310,
      child: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: target,
                initialZoom: _esriSatelliteMaxZoom,
                maxZoom: _esriSatelliteMaxZoom,
                cameraConstraint: CameraConstraint.contain(
                  bounds: _malitaBounds,
                ),
                onMapReady: () {
                  _mapReady = true;
                  _fitTargetAndLocation();
                },
              ),
              children: [
                // Esri ArcGIS World Imagery supplies the satellite tiles
                // displayed by the flutter_map library.
                TileLayer(
                  urlTemplate:
                      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                  userAgentPackageName: 'com.example.projectm',
                  tileBounds: _malitaBounds,
                  maxZoom: _esriSatelliteMaxZoom,
                  maxNativeZoom: _esriSatelliteMaxNativeZoom,
                ),
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: target,
                      radius: 15,
                      useRadiusInMeter: true,
                      color: color.withValues(alpha: 0.22),
                      borderColor: color,
                      borderStrokeWidth: 2,
                    ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: target,
                      width: 42,
                      height: 42,
                      child: Icon(
                        Icons.location_pin,
                        color: color,
                        size: 42,
                        shadows: const [
                          Shadow(color: Colors.black54, blurRadius: 5),
                        ],
                      ),
                    ),
                    if (position != null)
                      Marker(
                        point: LatLng(position.latitude, position.longitude),
                        width: 116,
                        height: 116,
                        alignment: const Alignment(0, 0.7),
                        child: const _CurrentLocationMarker(),
                      ),
                  ],
                ),
                RichAttributionWidget(
                  attributions: const [
                    TextSourceAttribution('Esri, Maxar, Earthstar Geographics'),
                  ],
                ),
              ],
            ),
          ),
          Positioned(
            top: 12,
            left: 12,
            child: _MapChip(
              icon: Icons.satellite_alt_outlined,
              label: 'SATELLITE NAVIGATION',
              color: app.themedColor(context, app.appBark),
            ),
          ),
          Positioned(
            top: 12,
            right: 12,
            child: _MapChip(
              icon: Icons.radio_button_checked_rounded,
              label: '15 m ZONE',
              color: app.themedColor(context, app.appLeaf),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 67,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                tooltip: 'Show my location and pin',
                onPressed: _fitTargetAndLocation,
                icon: Icon(Icons.fit_screen_rounded),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      widget.withinTestArea
                          ? Icons.verified_rounded
                          : Icons.my_location_rounded,
                      color: color,
                      size: 17,
                    ),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        status,
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (position == null) Center(child: _MapWaitingIndicator()),
        ],
      ),
    );
  }
}

// Retained as a local no-tile fallback for a future offline map toggle.
// ignore: unused_element
class _OfflineProximityMap extends StatelessWidget {
  const _OfflineProximityMap({
    required this.area,
    required this.position,
    required this.distanceMeters,
    required this.withinTestArea,
  });

  final SamplingArea area;
  final Position? position;
  final double? distanceMeters;
  final bool withinTestArea;

  @override
  Widget build(BuildContext context) {
    final statusColor = withinTestArea
        ? app.themedColor(context, app.appLeaf)
        : app.themedColor(context, app.appBark);
    final statusText = position == null
        ? 'Searching for your current location…'
        : withinTestArea
        ? 'Arrival confirmed — inside the 15 m circle'
        : '${distanceMeters!.toStringAsFixed(1)} m from the sampling point';

    return _MapFrame(
      height: 286,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _OfflineMapPainter(
                area: area,
                position: position,
                withinTestArea: withinTestArea,
              ),
            ),
          ),
          Positioned(
            top: 12,
            left: 12,
            child: _MapChip(
              icon: Icons.offline_pin_rounded,
              label: 'OFFLINE GPS MAP',
              color: app.themedColor(context, app.appBark),
            ),
          ),
          Positioned(
            top: 12,
            right: 12,
            child: _MapChip(
              icon: Icons.radio_button_checked_rounded,
              label: '15 m ZONE',
              color: app.themedColor(context, app.appLeaf),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(9),
                boxShadow: const [
                  BoxShadow(color: Color(0x22000000), blurRadius: 8),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      withinTestArea
                          ? Icons.verified_rounded
                          : Icons.my_location_rounded,
                      color: statusColor,
                      size: 17,
                    ),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        statusText,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (position == null) Center(child: _MapWaitingIndicator()),
        ],
      ),
    );
  }
}

class _MapChip extends StatelessWidget {
  const _MapChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.91),
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 5)],
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.35,
            ),
          ),
        ],
      ),
    ),
  );
}

class _MapWaitingIndicator extends StatelessWidget {
  const _MapWaitingIndicator();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 16,
            width: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 9),
          Text(
            'Getting GPS position',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}

class _OfflineMapPainter extends CustomPainter {
  const _OfflineMapPainter({
    required this.area,
    required this.position,
    required this.withinTestArea,
  });

  final SamplingArea area;
  final Position? position;
  final bool withinTestArea;

  @override
  void paint(Canvas canvas, Size size) {
    final target = Offset(size.width / 2, size.height / 2 - 4);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE6ECE5),
    );
    _paintTerrain(canvas, size);

    // The map shows an 80 m square around the saved point. This keeps the
    // 15 m geofence legible even when the operator is still far away.
    final metersToPixels = math.min(
      (size.width - 42) / 80,
      (size.height - 70) / 80,
    );
    final zoneRadius = 15 * metersToPixels;
    final zoneColor = withinTestArea ? app.appLeaf : const Color(0xFF4E9A68);
    canvas.drawCircle(
      target,
      zoneRadius,
      Paint()..color = zoneColor.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      target,
      zoneRadius,
      Paint()
        ..color = zoneColor.withValues(alpha: 0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    _paintTargetMarker(canvas, target, zoneColor);
    if (position != null) {
      _paintCurrentLocation(canvas, size, target, metersToPixels);
    }
  }

  void _paintTerrain(Canvas canvas, Size size) {
    final roadOutline = Paint()
      ..color = const Color(0xFFC2CBC2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round;
    final road = Paint()
      ..color = const Color(0xFFF9FAF7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final paths = [
      [
        Offset(-10, size.height * .78),
        Offset(size.width * .28, size.height * .60),
        Offset(size.width * .62, size.height * .62),
        Offset(size.width + 12, size.height * .42),
      ],
      [
        Offset(size.width * .12, -8),
        Offset(size.width * .25, size.height * .28),
        Offset(size.width * .18, size.height * .47),
        Offset(size.width * .39, size.height + 8),
      ],
      [
        Offset(size.width * .72, -8),
        Offset(size.width * .62, size.height * .22),
        Offset(size.width * .77, size.height * .44),
        Offset(size.width * .66, size.height + 8),
      ],
    ];
    for (final points in paths) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, roadOutline);
      canvas.drawPath(path, road);
    }

    final foliage = Paint()..color = const Color(0xFFCADACB);
    for (final rect in [
      Rect.fromLTWH(
        size.width * .02,
        size.height * .11,
        size.width * .16,
        size.height * .17,
      ),
      Rect.fromLTWH(
        size.width * .79,
        size.height * .14,
        size.width * .14,
        size.height * .20,
      ),
      Rect.fromLTWH(
        size.width * .44,
        size.height * .73,
        size.width * .19,
        size.height * .13,
      ),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(12)),
        foliage,
      );
    }
  }

  void _paintTargetMarker(Canvas canvas, Offset target, Color color) {
    canvas.drawCircle(target, 13, Paint()..color = Colors.white);
    canvas.drawCircle(target, 10, Paint()..color = color);
    canvas.drawCircle(target, 4, Paint()..color = Colors.white);
  }

  void _paintCurrentLocation(
    Canvas canvas,
    Size size,
    Offset target,
    double metersToPixels,
  ) {
    final gps = position!;
    final eastDistance =
        Geolocator.distanceBetween(
          area.latitude,
          area.longitude,
          area.latitude,
          gps.longitude,
        ) *
        (gps.longitude >= area.longitude ? 1 : -1);
    final northDistance =
        Geolocator.distanceBetween(
          area.latitude,
          area.longitude,
          gps.latitude,
          area.longitude,
        ) *
        (gps.latitude >= area.latitude ? 1 : -1);
    final desired = Offset(
      target.dx + eastDistance * metersToPixels,
      target.dy - northDistance * metersToPixels,
    );
    const inset = 23.0;
    final visible =
        desired.dx >= inset &&
        desired.dx <= size.width - inset &&
        desired.dy >= inset &&
        desired.dy <= size.height - inset;
    final marker = Offset(
      desired.dx.clamp(inset, size.width - inset).toDouble(),
      desired.dy.clamp(inset, size.height - inset).toDouble(),
    );

    if (!visible) {
      final direction = (desired - target);
      final angle = math.atan2(direction.dy, direction.dx);
      canvas.save();
      canvas.translate(marker.dx, marker.dy);
      canvas.rotate(angle);
      final arrow = Path()
        ..moveTo(13, 0)
        ..lineTo(-8, -8)
        ..lineTo(-3, 0)
        ..lineTo(-8, 8)
        ..close();
      canvas.drawPath(arrow, Paint()..color = const Color(0xFF2878D4));
      canvas.restore();
      return;
    }

    final accuracyRadius = (gps.accuracy.clamp(4, 18) * metersToPixels)
        .toDouble();
    canvas.drawCircle(
      marker,
      accuracyRadius,
      Paint()..color = const Color(0x332878D4),
    );
    canvas.drawCircle(marker, 12, Paint()..color = Colors.white);
    canvas.drawCircle(marker, 8, Paint()..color = const Color(0xFF2878D4));
  }

  @override
  bool shouldRepaint(covariant _OfflineMapPainter oldDelegate) =>
      oldDelegate.area != area ||
      oldDelegate.withinTestArea != withinTestArea ||
      oldDelegate.position?.latitude != position?.latitude ||
      oldDelegate.position?.longitude != position?.longitude ||
      oldDelegate.position?.accuracy != position?.accuracy;
}

class _GpsCard extends StatelessWidget {
  const _GpsCard({required this.position, required this.status});

  final Position? position;
  final String status;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: _cardDecoration(context),
    child: position == null
        ? Row(
            children: [
              Icon(
                Icons.location_searching_rounded,
                color: app.themedColor(context, app.appLeaf),
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  status,
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                status,
                style: TextStyle(
                  color: app.themedColor(context, app.appLeaf),
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: 8),
              _CoordinateLine(
                label: 'Latitude',
                value: position!.latitude.toStringAsFixed(6),
              ),
              SizedBox(height: 5),
              _CoordinateLine(
                label: 'Longitude',
                value: position!.longitude.toStringAsFixed(6),
              ),
              SizedBox(height: 5),
              _CoordinateLine(
                label: 'Accuracy',
                value: '+/- ${position!.accuracy.toStringAsFixed(1)} m',
              ),
            ],
          ),
  );
}

class _CoordinateLine extends StatelessWidget {
  const _CoordinateLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(
        '$label: ',
        style: TextStyle(
          color: app.themedColor(context, app.appBark).withValues(alpha: 0.62),
          fontWeight: FontWeight.w700,
        ),
      ),
      Expanded(
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
    ],
  );
}

class _ArrivalCard extends StatelessWidget {
  const _ArrivalCard({
    required this.distanceMeters,
    required this.bearingDegrees,
    required this.withinTestArea,
  });

  final double? distanceMeters;
  final double? bearingDegrees;
  final bool withinTestArea;

  @override
  Widget build(BuildContext context) {
    final color = withinTestArea
        ? app.themedColor(context, app.appLeaf)
        : app.themedColor(context, app.appSand);
    final message = distanceMeters == null
        ? 'Waiting for your GPS position.'
        : withinTestArea
        ? 'You are inside the 15 m test area.'
        : 'Move ${math.max(0, distanceMeters! - 15).ceil()} m closer to unlock the test.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: _cardDecoration(context, accent: color),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                withinTestArea
                    ? Icons.verified_rounded
                    : Icons.near_me_outlined,
                color: color,
                size: 19,
              ),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (distanceMeters != null) ...[
            SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _Metric(
                    label: 'Distance',
                    value: '${distanceMeters!.toStringAsFixed(1)} m',
                  ),
                ),
                Expanded(
                  child: _Metric(
                    label: 'Direction',
                    value:
                        '${bearingDegrees!.round()}° ${_compassPoint(bearingDegrees!)}',
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: app.themedColor(context, app.appBark).withValues(alpha: 0.58),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      SizedBox(height: 2),
      Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
    ],
  );
}

BoxDecoration _cardDecoration(BuildContext context, {Color? accent}) =>
    BoxDecoration(
      color: app.themedColor(context, app.appPaper),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: (accent ?? app.themedColor(context, app.appSage)).withValues(
          alpha: 0.55,
        ),
      ),
    );

double _bearingDegrees(Position position, SamplingArea area) {
  final latitude1 = position.latitude * math.pi / 180;
  final latitude2 = area.latitude * math.pi / 180;
  final deltaLongitude = (area.longitude - position.longitude) * math.pi / 180;
  final y = math.sin(deltaLongitude) * math.cos(latitude2);
  final x =
      math.cos(latitude1) * math.sin(latitude2) -
      math.sin(latitude1) * math.cos(latitude2) * math.cos(deltaLongitude);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

String _compassPoint(double degrees) {
  const points = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return points[((degrees + 22.5) ~/ 45) % points.length];
}
