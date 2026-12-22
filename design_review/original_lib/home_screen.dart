import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'app_assets.dart';
import 'app_theme.dart' as app;
import 'loading_screen.dart';
import 'log_in.dart';
import 'models/sampling_area.dart';
import 'models/soil_test_record.dart';
import 'models/user_profile.dart';
import 'navigation_screen.dart';
import 'services/auth_session.dart';
import 'services/field_data_store.dart';
import 'soil_test_screen.dart';
import 'widgets/three_dot_loading.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.user});

  final UserProfile user;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  StreamSubscription<Position>? _locationSubscription;
  Position? _currentPosition;
  String _locationStatus = 'Fetching location...';
  bool _isLocationLoading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_startLocationTracking());
  }

  @override
  void dispose() {
    unawaited(_locationSubscription?.cancel());
    super.dispose();
  }

  Future<void> _startLocationTracking() async {
    setState(() {
      _isLocationLoading = true;
      _locationStatus = 'Checking GPS access...';
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!mounted) return;

      if (!serviceEnabled) {
        setState(() {
          _isLocationLoading = false;
          _locationStatus = 'Location services are disabled.';
        });
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (!mounted) return;

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (!mounted) return;

        if (permission == LocationPermission.denied) {
          setState(() {
            _isLocationLoading = false;
            _locationStatus = 'Location permission denied.';
          });
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        setState(() {
          _isLocationLoading = false;
          _locationStatus = 'Location permission permanently denied.';
        });
        return;
      }

      await _locationSubscription?.cancel();
      if (!mounted) return;

      setState(() => _locationStatus = 'Waiting for satellite lock...');
      unawaited(_showLastKnownLocation());
      _locationSubscription =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 5,
            ),
          ).listen(
            (position) {
              if (!mounted) return;
              setState(() {
                _currentPosition = position;
                _isLocationLoading = false;
                _locationStatus = 'GPS signal acquired';
              });
            },
            onError: (_) {
              if (!mounted) return;
              setState(() {
                _isLocationLoading = false;
                _locationStatus = 'Unable to read current location.';
              });
            },
          );
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isLocationLoading = false;
        _locationStatus = 'Unable to start location tracking.';
      });
    }
  }

  Future<void> _showLastKnownLocation() async {
    try {
      final position = await Geolocator.getLastKnownPosition();
      if (!mounted || position == null || _currentPosition != null) return;

      setState(() {
        _currentPosition = position;
        _isLocationLoading = false;
        _locationStatus = 'Using recent location - improving accuracy...';
      });
    } on Exception {
      // A live GPS update is still being requested below.
    }
  }

  Future<void> _signOut() async {
    try {
      await AuthSession.clear();
    } on Exception {
      // Local storage errors must never trap a user on the signed-in screen.
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AppLoadingScreen(
          message: 'Signing you out...',
          replaceAll: true,
          destinationBuilder: _loginDestination,
        ),
      ),
    );
  }

  static Widget _loginDestination(BuildContext context) => const LoginScreen();

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$feature will be available in the field module.'),
        backgroundColor: app.appBark,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  void _handleQuickAction(String feature) {
    if (feature == 'Navigate') {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const NavigationScreen()),
      );
      return;
    }

    if (feature == 'Test Soil') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const SoilTestScreen(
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
      return;
    }

    if (feature == 'Previous Tests') {
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (_) => const _PreviousTestsSheet(),
      );
      return;
    }

    _showComingSoon(feature);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: app.appPaper,
      body: DecoratedBox(
        decoration: const BoxDecoration(color: app.appPaper),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 22),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _HomeHeader(
                          user: widget.user,
                          onSignOut: () => unawaited(_signOut()),
                        ),
                        SizedBox(height: constraints.maxHeight < 720 ? 18 : 24),
                        _MissionSummary(user: widget.user),
                        const SizedBox(height: 14),
                        _LocationCard(
                          position: _currentPosition,
                          status: _locationStatus,
                          isLoading: _isLocationLoading,
                          onRetry: _startLocationTracking,
                        ),
                        const SizedBox(height: 16),
                        _QuickActions(onTap: _handleQuickAction),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.user, required this.onSignOut});

  final UserProfile user;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(
        color: app.appPaper.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.08),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: app.appPaper,
              shape: BoxShape.circle,
              border: Border.all(color: app.appMutedOlive, width: 1.2),
            ),
            child: ClipOval(
              child: Image.asset(
                AppAssets.logoBadge,
                fit: BoxFit.contain,
                cacheWidth: AppImageCache.logoBadge,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.eco, color: app.appLeaf),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _greeting,
                  style: TextStyle(
                    color: app.appBark.withValues(alpha: 0.68),
                    fontFamily: app.appFontSans,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: app.appLeaf,
                    fontFamily: app.appFontSerif,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            tooltip: 'Sign out',
            onPressed: onSignOut,
            style: IconButton.styleFrom(
              backgroundColor: app.appSage,
              foregroundColor: app.appBark,
              fixedSize: const Size(40, 40),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.logout_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }
}

class _MissionSummary extends StatefulWidget {
  const _MissionSummary({required this.user});

  final UserProfile user;

  @override
  State<_MissionSummary> createState() => _MissionSummaryState();
}

class _MissionSummaryState extends State<_MissionSummary> {
  Timer? _backgroundTimer;
  int _backgroundIndex = 0;

  @override
  void initState() {
    super.initState();
    _backgroundTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        setState(() {
          _backgroundIndex =
              (_backgroundIndex + 1) % AppAssets.dashboardBackgrounds.length;
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final imagePath in AppAssets.dashboardBackgrounds) {
      precacheImage(AssetImage(imagePath), context);
    }
  }

  @override
  void dispose() {
    _backgroundTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 176,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage.withValues(alpha: 0.7)),
        boxShadow: [
          BoxShadow(
            color: app.appBark.withValues(alpha: 0.12),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 650),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: Image.asset(
                AppAssets.dashboardBackgrounds[_backgroundIndex],
                key: ValueKey(_backgroundIndex),
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                cacheWidth: AppImageCache.missionBackground,
                errorBuilder: (_, _, _) => Container(color: app.appSage),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    app.appBark.withValues(alpha: 0.90),
                    app.appBark.withValues(alpha: 0.70),
                    app.appBark.withValues(alpha: 0.18),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                const _Pill(
                  icon: Icons.route_outlined,
                  label: 'Field Dashboard',
                  color: app.appSage,
                ),
                const SizedBox(height: 20),
                const Text(
                  'Ready for mangrove sampling',
                  style: TextStyle(
                    color: app.appPaper,
                    fontFamily: app.appFontSerif,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Logged in as ${widget.user.email}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: app.appPaper.withValues(alpha: 0.74),
                    fontFamily: app.appFontSans,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({
    required this.position,
    required this.status,
    required this.isLoading,
    required this.onRetry,
  });

  final Position? position;
  final String status;
  final bool isLoading;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final hasPosition = position != null;
    final place = hasPosition ? _resolvePlace(position!) : null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: app.appPaper.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSand.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: app.appLeaf.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: isLoading
                    ? const Icon(
                        Icons.location_searching_rounded,
                        color: app.appLeaf,
                        size: 19,
                      )
                    : const Icon(
                        Icons.my_location,
                        color: app.appLeaf,
                        size: 19,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'GPS Location',
                      style: TextStyle(
                        color: app.appBark,
                        fontFamily: app.appFontSerif,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: TextStyle(
                        color: hasPosition
                            ? app.appLeaf
                            : app.appBark.withValues(alpha: 0.58),
                        fontFamily: app.appFontSans,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh GPS',
                onPressed: onRetry,
                style: IconButton.styleFrom(
                  backgroundColor: app.appPaper,
                  foregroundColor: app.appBark,
                  fixedSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (hasPosition)
            Column(
              children: [
                _GpsRow(
                  label: 'Latitude',
                  value: position!.latitude.toStringAsFixed(6),
                ),
                const SizedBox(height: 6),
                _GpsRow(
                  label: 'Longitude',
                  value: position!.longitude.toStringAsFixed(6),
                ),
                const SizedBox(height: 6),
                _GpsRow(label: 'Place', value: place!),
                const SizedBox(height: 6),
                _GpsRow(
                  label: 'Accuracy',
                  value: '+/- ${position!.accuracy.toStringAsFixed(1)} m',
                ),
              ],
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: app.appPaper,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: app.appSage.withValues(alpha: 0.45)),
              ),
              child: Text(
                'Keep GPS enabled so sampling points can be matched with field data.',
                style: TextStyle(
                  color: app.appBark.withValues(alpha: 0.72),
                  fontFamily: app.appFontSans,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GpsRow extends StatelessWidget {
  const _GpsRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: app.appPaper,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.appSage.withValues(alpha: 0.38)),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: app.appBark.withValues(alpha: 0.62),
              fontFamily: app.appFontSans,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: app.appBark,
                fontFamily: app.appFontSans,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.onTap});

  final ValueChanged<String> onTap;

  static const actions = [
    _ActionData('Navigate', Icons.navigation_outlined, app.appLeaf),
    _ActionData('Soil Data', Icons.science_outlined, app.appSand),
    _ActionData('Test Soil', Icons.sensors_outlined, app.appLeaf),
    _ActionData('Previous Tests', Icons.history_rounded, app.appMutedOlive),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 10),
          child: Text(
            'Quick Actions',
            style: TextStyle(
              color: app.appBark,
              fontFamily: app.appFontSerif,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: actions.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.65,
          ),
          itemBuilder: (context, index) {
            final action = actions[index];
            return _ActionTile(
              action: action,
              onTap: () => onTap(action.label),
            );
          },
        ),
      ],
    );
  }
}

class _PreviousTestsSheet extends StatefulWidget {
  const _PreviousTestsSheet();

  @override
  State<_PreviousTestsSheet> createState() => _PreviousTestsSheetState();
}

class _PreviousTestsSheetState extends State<_PreviousTestsSheet> {
  DateTime? _selectedDate;
  late final Future<List<SoilTestRecord>> _testsFuture =
      FieldDataStore.loadTests();

  Future<void> _selectDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Find tests by date',
    );
    if (selected != null && mounted) setState(() => _selectedDate = selected);
  }

  bool _matchesDate(SoilTestRecord record) {
    final selected = _selectedDate;
    if (selected == null) return true;
    final date = record.recordedAt.toLocal();
    return date.year == selected.year &&
        date.month == selected.month &&
        date.day == selected.day;
  }

  String _dateLabel(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;

    return SafeArea(
      top: false,
      child: FutureBuilder<List<SoilTestRecord>>(
        future: _testsFuture,
        builder: (context, snapshot) {
          final records = snapshot.data ?? [];
          final filteredRecords = records.where(_matchesDate).toList();
          return Container(
            height: screenHeight * 0.76,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            decoration: const BoxDecoration(
              color: app.appPaper,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: app.appSage,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: app.appLeaf.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.history_rounded,
                        color: app.appLeaf,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Previous Tests',
                            style: TextStyle(
                              color: app.appBark,
                              fontFamily: app.appFontSerif,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Saved locally on this phone',
                            style: TextStyle(
                              color: app.appMutedOlive,
                              fontFamily: app.appFontSans,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (snapshot.connectionState == ConnectionState.done)
                      _TestCount(count: filteredRecords.length),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(color: app.appSage.withValues(alpha: 0.55), height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _selectDate,
                        icon: const Icon(Icons.calendar_month_outlined, size: 18),
                        label: Text(
                          _selectedDate == null
                              ? 'Search by date'
                              : _dateLabel(_selectedDate!),
                        ),
                      ),
                    ),
                    if (_selectedDate != null) ...[
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: 'Clear date filter',
                        onPressed: () => setState(() => _selectedDate = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: snapshot.connectionState != ConnectionState.done
                      ? const Center(child: CircularProgressIndicator())
                      : records.isEmpty
                      ? const Center(child: _NoPreviousTests())
                      : filteredRecords.isEmpty
                      ? Center(
                          child: _NoTestsForDate(
                            date: _selectedDate!,
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.only(bottom: 6),
                          itemCount: filteredRecords.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, index) =>
                              _TestRecordTile(record: filteredRecords[index]),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TestCount extends StatelessWidget {
  const _TestCount({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: app.appSage.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      '$count ${count == 1 ? 'test' : 'tests'}',
      style: const TextStyle(
        color: app.appBark,
        fontFamily: app.appFontSans,
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _NoPreviousTests extends StatelessWidget {
  const _NoPreviousTests();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.assignment_outlined, color: app.appMutedOlive, size: 40),
      SizedBox(height: 10),
      Text(
        'No previous tests saved',
        style: TextStyle(
          color: app.appBark,
          fontFamily: app.appFontSans,
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      ),
      SizedBox(height: 5),
      Text(
        'Tests recorded on this phone will appear here.',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: app.appMutedOlive,
          fontFamily: app.appFontSans,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  ));
}

class _NoTestsForDate extends StatelessWidget {
  const _NoTestsForDate({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final label =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.event_busy_outlined, color: app.appMutedOlive, size: 40),
          const SizedBox(height: 10),
          const Text(
            'No tests on this date',
            style: TextStyle(
              color: app.appBark,
              fontFamily: app.appFontSans,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'No saved soil tests match $label.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: app.appMutedOlive,
              fontFamily: app.appFontSans,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _TestRecordTile extends StatelessWidget {
  const _TestRecordTile({required this.record});

  final SoilTestRecord record;

  @override
  Widget build(BuildContext context) {
    final date = record.recordedAt.toLocal();
    final formattedDate =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final species = record.recommendedSpecies ?? 'No exact recommendation';
    final hasRecommendation = record.recommendedSpecies != null;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasRecommendation
            ? app.appLeaf.withValues(alpha: 0.07)
            : app.appPaper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (hasRecommendation ? app.appLeaf : app.appSage).withValues(
            alpha: 0.48,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: (hasRecommendation ? app.appLeaf : app.appSand)
                      .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  hasRecommendation
                      ? Icons.eco_rounded
                      : Icons.info_outline_rounded,
                  color: hasRecommendation ? app.appLeaf : app.appBark,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      species,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: app.appBark,
                        fontFamily: app.appFontSerif,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      record.areaName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: app.appBark.withValues(alpha: 0.66),
                        fontFamily: app.appFontSans,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formattedDate,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: app.appMutedOlive,
                  fontFamily: app.appFontSans,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TestMetricsRow(
            metrics: [
              _TestMetric(label: 'Salinity', value: '${record.salinity} ppt'),
              _TestMetric(label: 'pH', value: record.ph?.toString() ?? '—'),
              _TestMetric(label: 'Moisture', value: '${record.moisture}%'),
            ],
          ),
          const SizedBox(height: 8),
          _TestMetricsRow(
            metrics: [
              _TestMetric(label: 'N', value: '${record.nitrogen} mg/kg'),
              _TestMetric(label: 'P', value: '${record.phosphorus} mg/kg'),
              _TestMetric(label: 'K', value: '${record.potassium} mg/kg'),
            ],
          ),
          if (record.soilType != null) ...[
            const SizedBox(height: 10),
            Text(
              'Soil type: ${record.soilType}',
              style: TextStyle(
                color: app.appBark.withValues(alpha: 0.64),
                fontFamily: app.appFontSans,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TestMetricsRow extends StatelessWidget {
  const _TestMetricsRow({required this.metrics});

  final List<_TestMetric> metrics;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var index = 0; index < metrics.length; index++) ...[
        Expanded(child: metrics[index]),
        if (index < metrics.length - 1) const SizedBox(width: 7),
      ],
    ],
  );
}

class _TestMetric extends StatelessWidget {
  const _TestMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    decoration: BoxDecoration(
      color: app.appPaper.withValues(alpha: 0.82),
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: app.appSage.withValues(alpha: 0.36)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: app.appBark.withValues(alpha: 0.55),
            fontFamily: app.appFontSans,
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: app.appBark,
            fontFamily: app.appFontSans,
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class _ActionTile extends StatefulWidget {
  const _ActionTile({required this.action, required this.onTap});

  final _ActionData action;
  final VoidCallback onTap;

  @override
  State<_ActionTile> createState() => _ActionTileState();
}

class _ActionTileState extends State<_ActionTile> {
  bool _isPressed = false;
  bool _isOpening = false;

  void _setPressed(bool value) {
    if (_isPressed != value) {
      setState(() => _isPressed = value);
    }
  }

  Future<void> _openAction() async {
    if (_isOpening) return;
    setState(() {
      _isOpening = true;
      _isPressed = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    setState(() {
      _isOpening = false;
      _isPressed = false;
    });
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open ${widget.action.label}',
      child: AnimatedScale(
        scale: _isPressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Material(
          color: widget.action.color.withValues(alpha: 0.10),
          elevation: _isPressed ? 0 : 2,
          shadowColor: widget.action.color.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: _openAction,
            onTapDown: (_) {
              if (!_isOpening) _setPressed(true);
            },
            onTapUp: (_) {
              if (!_isOpening) _setPressed(false);
            },
            onTapCancel: () {
              if (!_isOpening) _setPressed(false);
            },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.action.color.withValues(alpha: 0.52),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: widget.action.color,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      widget.action.icon,
                      color: app.appPaper,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.action.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: app.appBark,
                            fontFamily: app.appFontSans,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tap to open',
                          style: TextStyle(
                            color: app.appBark.withValues(alpha: 0.62),
                            fontFamily: app.appFontSans,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: _isOpening
                        ? ThreeDotLoading(
                            key: const ValueKey('opening'),
                            color: widget.action.color,
                          )
                        : Icon(
                            Icons.arrow_forward_rounded,
                            key: const ValueKey('arrow'),
                            color: widget.action.color,
                            size: 19,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: app.appBark, size: 15),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: app.appBark,
              fontFamily: app.appFontSans,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionData {
  const _ActionData(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

String _resolvePlace(Position position) {
  const places = [
    _KnownPlace(
      name: 'Malita, Davao Occidental',
      latitude: 6.4156,
      longitude: 125.6117,
      matchRadiusKm: 35,
    ),
    _KnownPlace(
      name: 'General Santos City',
      latitude: 6.1164,
      longitude: 125.1716,
      matchRadiusKm: 35,
    ),
  ];

  final nearest = places
      .map(
        (place) => _PlaceMatch(
          place: place,
          distanceKm: _distanceKm(
            position.latitude,
            position.longitude,
            place.latitude,
            place.longitude,
          ),
        ),
      )
      .reduce(
        (closest, candidate) =>
            candidate.distanceKm < closest.distanceKm ? candidate : closest,
      );

  if (nearest.distanceKm <= nearest.place.matchRadiusKm) {
    return nearest.place.name;
  }

  if (nearest.distanceKm <= 80) {
    return 'Near ${nearest.place.name}';
  }

  return 'Outside Malita/GenSan area';
}

double _distanceKm(
  double startLatitude,
  double startLongitude,
  double endLatitude,
  double endLongitude,
) {
  const earthRadiusKm = 6371.0;
  final latitudeDistance = _toRadians(endLatitude - startLatitude);
  final longitudeDistance = _toRadians(endLongitude - startLongitude);
  final startLatitudeRadians = _toRadians(startLatitude);
  final endLatitudeRadians = _toRadians(endLatitude);
  final halfChord =
      math.sin(latitudeDistance / 2) * math.sin(latitudeDistance / 2) +
      math.cos(startLatitudeRadians) *
          math.cos(endLatitudeRadians) *
          math.sin(longitudeDistance / 2) *
          math.sin(longitudeDistance / 2);
  final angularDistance =
      2 * math.atan2(math.sqrt(halfChord), math.sqrt(1 - halfChord));

  return earthRadiusKm * angularDistance;
}

double _toRadians(double degrees) => degrees * math.pi / 180;

class _KnownPlace {
  const _KnownPlace({
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.matchRadiusKm,
  });

  final String name;
  final double latitude;
  final double longitude;
  final double matchRadiusKm;
}

class _PlaceMatch {
  const _PlaceMatch({required this.place, required this.distanceKm});

  final _KnownPlace place;
  final double distanceKm;
}
