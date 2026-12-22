import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'app_theme.dart' as app;
import 'models/sampling_area.dart';
import 'services/field_data_store.dart';
import 'soil_test_screen.dart';
import 'widgets/three_dot_loading.dart';

final _philippinesBounds = LatLngBounds(
  LatLng(4.2, 116.7),
  LatLng(21.4, 126.7),
);
final _philippinesCenter = LatLng(12.8797, 121.7740);

// World Imagery coverage is not available consistently at its highest levels.
// Level 18 still gives a detailed view for placing a sampling pin.
const _esriSatelliteMaxZoom = 18.0;
const _esriSatelliteMaxNativeZoom = 18;

class NavigationScreen extends StatefulWidget {
  const NavigationScreen({super.key});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  static const _testRadiusMeters = 15.0;

  StreamSubscription<Position>? _positionSubscription;
  List<SamplingArea> _areas = [];
  String? _selectedAreaId;
  Position? _position;
  String _gpsStatus = 'Checking GPS access...';
  bool _loadingAreas = true;
  bool _wasWithinTestArea = false;
  bool _isAddingTemporaryArea = false;
  String? _lastTestedAreaId;
  final _navigationMapKey = GlobalKey();
  OverlayEntry? _temporaryPinNotification;
  Timer? _temporaryPinNotificationTimer;

  bool get _hasCompletedSelectedArea => _lastTestedAreaId == _selectedAreaId;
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
    unawaited(_loadAreas());
    unawaited(_startGps());
  }

  @override
  void dispose() {
    unawaited(_positionSubscription?.cancel());
    _temporaryPinNotificationTimer?.cancel();
    _temporaryPinNotification?.remove();
    super.dispose();
  }

  Future<void> _loadAreas() async {
    final areas = await FieldDataStore.loadAreas();
    if (!mounted) return;
    setState(() {
      _areas = areas;
      _selectedAreaId = areas.isEmpty ? null : areas.first.id;
      _loadingAreas = false;
    });
  }

  Future<void> _startGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) {
          setState(() => _gpsStatus = 'Location services are disabled.');
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() => _gpsStatus = 'Location permission is required.');
        return;
      }

      await _positionSubscription?.cancel();
      unawaited(_showLastKnownPosition());
      _positionSubscription =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 3,
            ),
          ).listen(
            (position) {
              if (!mounted) return;
              final area = _selectedArea;
              final distance = area == null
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
                _gpsStatus = 'GPS signal acquired';
                _wasWithinTestArea = isNowWithinTestArea;
              });
              if (hasJustArrived) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('You are inside the 15 m sampling area.'),
                    backgroundColor: app.appLeaf,
                  ),
                );
              }
            },
            onError: (_) {
              if (mounted) {
                setState(() => _gpsStatus = 'Unable to read location.');
              }
            },
          );
    } on Exception {
      if (mounted) {
        setState(() => _gpsStatus = 'Unable to start GPS.');
      }
    }
  }

  Future<void> _showLastKnownPosition() async {
    try {
      final position = await Geolocator.getLastKnownPosition();
      if (!mounted || position == null || _position != null) return;

      setState(() {
        _position = position;
        _gpsStatus = 'Using recent location - improving accuracy...';
      });
    } on Exception {
      // A live GPS update is still being requested below.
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
    await FieldDataStore.saveTemporaryArea(area);
    if (!mounted) return;
    setState(() {
      _areas = [..._areas, area];
      _selectedAreaId = area.id;
      _wasWithinTestArea = false;
      _isAddingTemporaryArea = false;
      _lastTestedAreaId = null;
    });
    await _showPinSavedLoading();
    if (!mounted) return;
    _showTemporaryPinNotification();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openNavigationMap());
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
                color: app.appPaper,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: app.appBark.withValues(alpha: 0.22),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.add_location_alt_rounded,
                    color: app.appLeaf,
                    size: 26,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Saving sampling pin',
                    style: TextStyle(
                      color: app.appBark,
                      fontFamily: app.appFontSerif,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 12),
                  ThreeDotLoading(
                    color: app.appLeaf,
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
    _temporaryPinNotificationTimer?.cancel();
    _temporaryPinNotification?.remove();

    final overlay = Overlay.of(context, rootOverlay: true);
    _temporaryPinNotification = OverlayEntry(
      builder: (context) => Positioned(
        top: MediaQuery.paddingOf(context).top + 12,
        left: 16,
        right: 16,
        child: Material(
          color: Colors.transparent,
          child: Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: app.appLeaf,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: app.appBark.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Text(
                'Temporary sampling pin saved. You can now navigate to it.',
                style: TextStyle(
                  color: app.appPaper,
                  fontFamily: app.appFontSans,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_temporaryPinNotification!);
    _temporaryPinNotificationTimer = Timer(const Duration(seconds: 3), () {
      _temporaryPinNotification?.remove();
      _temporaryPinNotification = null;
    });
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
    if (area == null) return;

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            SoilTestScreen(area: area, isTemporaryHardwareTest: true),
      ),
    );
    if (!mounted || completed != true) return;
    setState(() => _lastTestedAreaId = area.id);
  }

  void _resetTest() => setState(() => _lastTestedAreaId = null);

  Future<void> _clearTemporaryAreas() async {
    if (_temporaryAreaCount == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete temporary pins?'),
        content: const Text(
          'This removes all temporary sampling pins from this phone. Website-assigned areas and saved test records are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete pins'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await FieldDataStore.clearTemporaryAreas();
    if (!mounted) return;
    final remainingAreas = _areas
        .where((area) => !area.id.startsWith('temporary_'))
        .toList();
    setState(() {
      _areas = remainingAreas;
      _selectedAreaId = remainingAreas.isEmpty ? null : remainingAreas.first.id;
      _lastTestedAreaId = null;
      _isAddingTemporaryArea = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final area = _selectedArea;
    final distance = _distanceMeters;
    final bearing = area == null || _position == null
        ? null
        : _bearingDegrees(_position!, area);

    return Scaffold(
      backgroundColor: app.appPaper,
      appBar: AppBar(title: const Text('Sampling Navigation')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const _NavigationHeading(),
            const SizedBox(height: 10),
            if (_loadingAreas)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(28),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_areas.isEmpty)
              _LeafletTemporaryAreaPicker(
                position: _position,
                gpsStatus: _gpsStatus,
                onSave: _saveTemporaryArea,
              )
            else ...[
              Text(
                'Use the satellite map to reach the active sampling point, then test inside the 15 m zone.',
                style: TextStyle(
                  color: app.appBark.withValues(alpha: 0.66),
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 20),
              if (!_isAddingTemporaryArea) ...[
                KeyedSubtree(
                  key: _navigationMapKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _SectionTitle(title: 'Satellite navigation map'),
                      const SizedBox(height: 8),
                      _SatelliteProximityMap(
                        area: area!,
                        position: _position,
                        distanceMeters: distance,
                        withinTestArea: _isWithinTestArea,
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              const Divider(height: 1),
              const SizedBox(height: 8),
              const _SectionTitle(title: 'Manage temporary pins'),
              Wrap(
                spacing: 4,
                runSpacing: 2,
                children: [
                  TextButton.icon(
                    onPressed: () => setState(
                      () => _isAddingTemporaryArea = !_isAddingTemporaryArea,
                    ),
                    icon: Icon(
                      _isAddingTemporaryArea
                          ? Icons.close_rounded
                          : Icons.add_location_alt_outlined,
                    ),
                    label: Text(
                      _isAddingTemporaryArea
                          ? 'Cancel pin drop'
                          : 'Add a temporary pin',
                    ),
                  ),
                  if (_temporaryAreaCount > 0)
                    TextButton.icon(
                      onPressed: _clearTemporaryAreas,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Delete temporary pins'),
                      style: TextButton.styleFrom(
                        foregroundColor: app.appDanger,
                      ),
                    ),
                ],
              ),
              if (_isAddingTemporaryArea) ...[
                const SizedBox(height: 8),
                _LeafletTemporaryAreaPicker(
                  position: _position,
                  gpsStatus: _gpsStatus,
                  onSave: _saveTemporaryArea,
                ),
              ],
            ],
            const SizedBox(height: 20),
            const _SectionTitle(title: 'Your GPS location'),
            const SizedBox(height: 8),
            _GpsCard(position: _position, status: _gpsStatus),
            if (area != null) ...[
              const SizedBox(height: 12),
              const Text(
                'Arrival check',
                style: TextStyle(
                  color: app.appBark,
                  fontFamily: app.appFontSerif,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              _ArrivalCard(
                distanceMeters: distance,
                bearingDegrees: bearing,
                withinTestArea: _isWithinTestArea,
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 40,
                child: FilledButton.icon(
                  onPressed: !_hasCompletedSelectedArea ? _openTest : null,
                  icon: const Icon(Icons.science_outlined, size: 18),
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
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _resetTest,
                    icon: const Icon(Icons.restart_alt_rounded, size: 17),
                    label: const Text('Reset test for this pin'),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                'Pinned and website-assigned areas are saved on this phone, so you can navigate and test without internet.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: app.appBark.withValues(alpha: 0.62),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: const TextStyle(
      color: app.appBark,
      fontFamily: app.appFontSerif,
      fontSize: 18,
      fontWeight: FontWeight.w800,
    ),
  );
}

class _NavigationHeading extends StatelessWidget {
  const _NavigationHeading();

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      Icon(Icons.navigation_outlined, color: app.appLeaf, size: 18),
      SizedBox(width: 7),
      Text(
        'Navigate to a sampling point',
        style: TextStyle(
          color: app.appBark,
          fontFamily: app.appFontSerif,
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}

class _TemporaryPinInstructions extends StatelessWidget {
  const _TemporaryPinInstructions({required this.ready});

  final bool ready;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Row(
        children: [
          Icon(Icons.add_location_alt_outlined, color: app.appLeaf, size: 17),
          SizedBox(width: 7),
          Text(
            'Drop a temporary sampling pin',
            style: TextStyle(
              color: app.appBark,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
      const SizedBox(height: 3),
      Padding(
        padding: const EdgeInsets.only(left: 24),
        child: Text(
          ready
              ? 'Tap the satellite map to place a pin. Tap again to move it.'
              : 'Waiting for GPS before you can place a pin.',
          style: TextStyle(
            color: app.appBark.withValues(alpha: 0.64),
            fontSize: 12,
            height: 1.25,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}

class _LeafletTemporaryAreaPicker extends StatefulWidget {
  const _LeafletTemporaryAreaPicker({
    required this.position,
    required this.gpsStatus,
    required this.onSave,
  });

  final Position? position;
  final String gpsStatus;
  final Future<void> Function(double latitude, double longitude) onSave;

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
    await widget.onSave(pin.latitude, pin.longitude);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final position = widget.position;
    final pin = _pin;
    final isReady = position != null;
    final initialTarget = position == null
        ? _philippinesCenter
        : LatLng(position.latitude, position.longitude);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TemporaryPinInstructions(ready: isReady),
        const SizedBox(height: 8),
        Container(
          height: 300,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: app.appSage.withValues(alpha: 0.8)),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: initialTarget,
                    initialZoom: isReady ? _esriSatelliteMaxZoom : 6,
                    maxZoom: _esriSatelliteMaxZoom,
                    cameraConstraint: CameraConstraint.contain(
                      bounds: _philippinesBounds,
                    ),
                    onMapReady: _moveToCurrentLocation,
                    onTap: isReady
                        ? (_, location) => setState(() => _pin = location)
                        : null,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                      userAgentPackageName: 'com.example.projectm',
                      tileBounds: _philippinesBounds,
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
                            width: 34,
                            height: 34,
                            child: const _CurrentLocationMarker(),
                          ),
                        if (pin != null)
                          Marker(
                            key: ValueKey(
                              'temporary-pin-${pin.latitude}-${pin.longitude}',
                            ),
                            point: pin,
                            width: 72,
                            height: 86,
                            alignment: Alignment.topCenter,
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
              const Positioned(
                top: 12,
                left: 12,
                child: _MapChip(
                  icon: Icons.map_outlined,
                  label: 'SATELLITE / ESRI',
                  color: app.appBark,
                ),
              ),
              if (!isReady)
                Center(
                  child: _MapStatusLabel(
                    icon: Icons.location_searching_rounded,
                    label: widget.gpsStatus,
                  ),
                )
              else if (pin == null)
                const Positioned(top: 64, left: 12, child: _MapHintChip()),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (pin != null)
          Text(
            'Pin: ${pin.latitude.toStringAsFixed(6)}, ${pin.longitude.toStringAsFixed(6)}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        if (pin != null) const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: pin == null || _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      color: app.appPaper,
                      strokeWidth: 2,
                    ),
                  )
                : const Icon(Icons.save_alt_rounded),
            label: Text(_saving ? 'Saving pin...' : 'Save pin and navigate'),
          ),
        ),
      ],
    );
  }
}

class _CurrentLocationMarker extends StatelessWidget {
  const _CurrentLocationMarker();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xFF2878D4),
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 4),
      boxShadow: const [BoxShadow(color: Color(0x552878D4), blurRadius: 8)],
    ),
  );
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
      child: SizedBox(
        width: 72,
        height: 86,
        child: Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            Positioned(
              bottom: 3,
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: app.appLeaf.withValues(alpha: 0.16),
                  border: Border.all(
                    color: app.appPaper.withValues(alpha: 0.85),
                    width: 2,
                  ),
                ),
              ),
            ),
            const Positioned(
              bottom: 0,
              child: Icon(
                Icons.location_on_rounded,
                color: app.appLeaf,
                size: 58,
                shadows: [
                  Shadow(
                    color: Color(0x66000000),
                    blurRadius: 7,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
            ),
            const Positioned(
              bottom: 27,
              child: Icon(Icons.eco_rounded, color: app.appPaper, size: 16),
            ),
            Positioned(
              top: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: app.appBark,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    'SAMPLING PIN',
                    style: TextStyle(
                      color: app.appPaper,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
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
}

class _MapHintChip extends StatelessWidget {
  const _MapHintChip();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 5)],
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.add_location_alt_rounded, color: app.appLeaf, size: 15),
          SizedBox(width: 5),
          Text(
            'Tap map to set pin',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    ),
  );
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
    await widget.onSave(pin.latitude, pin.longitude);
    if (mounted) setState(() => _saving = false);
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
          style: const TextStyle(
            color: app.appBark,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          hasGps
              ? 'Tap the offline map to place a pin. You can navigate and test this area immediately.'
              : 'Waiting for GPS before you can place a pin.',
          style: TextStyle(
            color: app.appBark.withValues(alpha: 0.66),
            height: 1.3,
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, 250);
            return Container(
              height: size.height,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: app.appSage.withValues(alpha: 0.8)),
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: hasGps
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
                    const Positioned(
                      top: 12,
                      left: 12,
                      child: _MapChip(
                        icon: Icons.touch_app_outlined,
                        label: 'TAP TO DROP PIN',
                        color: app.appBark,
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
                      const Center(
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
        const SizedBox(height: 10),
        if (pin != null)
          Text(
            'Pin: ${pin.latitude.toStringAsFixed(6)}, ${pin.longitude.toStringAsFixed(6)}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        if (pin != null) const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: pin == null || _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      color: app.appPaper,
                      strokeWidth: 2,
                    ),
                  )
                : const Icon(Icons.save_alt_rounded),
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
          Icon(icon, color: app.appLeaf, size: 19),
          const SizedBox(width: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 210),
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w700),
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

/// A small coordinate map that uses only the saved sampling point and GPS.
/// It intentionally does not request map tiles, so it remains usable offline.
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
    final color = widget.withinTestArea ? app.appLeaf : const Color(0xFF4E9A68);
    final status = position == null
        ? 'Searching for your current location…'
        : widget.withinTestArea
        ? 'Arrival confirmed — inside the 15 m circle'
        : '${widget.distanceMeters!.toStringAsFixed(1)} m from the sampling point';

    return Container(
      height: 310,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 1.4),
      ),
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
                  bounds: _philippinesBounds,
                ),
                onMapReady: () {
                  _mapReady = true;
                  _fitTargetAndLocation();
                },
              ),
              children: [
                TileLayer(
                  urlTemplate:
                      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                  userAgentPackageName: 'com.example.projectm',
                  tileBounds: _philippinesBounds,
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
                        width: 34,
                        height: 34,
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
          const Positioned(
            top: 12,
            left: 12,
            child: _MapChip(
              icon: Icons.satellite_alt_outlined,
              label: 'SATELLITE NAVIGATION',
              color: app.appBark,
            ),
          ),
          const Positioned(
            top: 12,
            right: 12,
            child: _MapChip(
              icon: Icons.radio_button_checked_rounded,
              label: '15 m ZONE',
              color: app.appLeaf,
            ),
          ),
          Positioned(
            right: 12,
            bottom: 67,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                tooltip: 'Show my location and pin',
                onPressed: _fitTargetAndLocation,
                icon: const Icon(Icons.fit_screen_rounded),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Icon(
                      widget.withinTestArea
                          ? Icons.verified_rounded
                          : Icons.my_location_rounded,
                      color: color,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status,
                        style: TextStyle(
                          color: color,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (position == null) const Center(child: _MapWaitingIndicator()),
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
    final statusColor = withinTestArea ? app.appLeaf : app.appBark;
    final statusText = position == null
        ? 'Searching for your current location…'
        : withinTestArea
        ? 'Arrival confirmed — inside the 15 m circle'
        : '${distanceMeters!.toStringAsFixed(1)} m from the sampling point';

    return Container(
      height: 286,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (withinTestArea ? app.appLeaf : app.appSage).withValues(
            alpha: 0.7,
          ),
          width: 1.4,
        ),
      ),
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
              color: app.appBark,
            ),
          ),
          const Positioned(
            top: 12,
            right: 12,
            child: _MapChip(
              icon: Icons.radio_button_checked_rounded,
              label: '15 m ZONE',
              color: app.appLeaf,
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Icon(
                      withinTestArea
                          ? Icons.verified_rounded
                          : Icons.my_location_rounded,
                      color: statusColor,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statusText,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (position == null) const Center(child: _MapWaitingIndicator()),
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
          const SizedBox(width: 4),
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
    child: const Padding(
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
    decoration: _cardDecoration(),
    child: position == null
        ? Row(
            children: [
              const Icon(Icons.location_searching_rounded, color: app.appLeaf),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                status,
                style: const TextStyle(
                  color: app.appLeaf,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              _CoordinateLine(
                label: 'Latitude',
                value: position!.latitude.toStringAsFixed(6),
              ),
              const SizedBox(height: 5),
              _CoordinateLine(
                label: 'Longitude',
                value: position!.longitude.toStringAsFixed(6),
              ),
              const SizedBox(height: 5),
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
          color: app.appBark.withValues(alpha: 0.62),
          fontWeight: FontWeight.w700,
        ),
      ),
      Expanded(
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.w800),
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
    final color = withinTestArea ? app.appLeaf : app.appSand;
    final message = distanceMeters == null
        ? 'Waiting for your GPS position.'
        : withinTestArea
        ? 'You are inside the 15 m test area.'
        : 'Move ${math.max(0, distanceMeters! - 15).ceil()} m closer to unlock the test.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: _cardDecoration(accent: color),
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
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (distanceMeters != null) ...[
            const SizedBox(height: 6),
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
          color: app.appBark.withValues(alpha: 0.58),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        value,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
    ],
  );
}

BoxDecoration _cardDecoration({Color? accent}) => BoxDecoration(
  color: app.appPaper,
  borderRadius: BorderRadius.circular(10),
  border: Border.all(color: (accent ?? app.appSage).withValues(alpha: 0.55)),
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
