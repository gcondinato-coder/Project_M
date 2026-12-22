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
import 'monitoring_screen.dart';
import 'navigation_screen.dart';
import 'quick_actions/quick_actions.dart';
import 'services/app_notifications.dart';
import 'services/auth_api.dart';
import 'services/auth_session.dart';
import 'services/field_data_store.dart';
import 'services/field_tutorial_controller.dart';
import 'services/location_service.dart';
import 'services/soil_ble_service.dart';
import 'services/soil_sync_service.dart';
import 'services/theme_preference.dart';
import 'services/tutorial_progress.dart';
import 'soil_test_screen.dart';
import 'widgets/guided_tour_overlay.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.user});

  final UserProfile user;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _sectionSpacing = 12.0;
  final _locationService = LocationService.shared;
  late final StreamSubscription<SamplingPointUpdate> _samplingPointSubscription;
  Position? _currentPosition;
  String _locationStatus = 'Fetching location...';
  bool _isLocationLoading = true;
  int _unreadSamplingPointCount = 0;
  final _homeScrollController = ScrollController();
  final _tutorialButtonKey = GlobalKey();
  final _locationTutorialKey = GlobalKey();
  final _bluetoothTutorialKey = GlobalKey();
  final _navigateTutorialKey = GlobalKey();
  final _testSoilTutorialKey = GlobalKey();
  final _previousTestsTutorialKey = GlobalKey();
  bool _isTutorialVisible = false;
  bool _tutorialOpenedThisVisit = false;
  final _fieldTutorial = FieldTutorialController();
  int _tutorialHomeStepIndex = 0;
  bool _tutorialRouteOpen = false;
  bool _isSigningOut = false;

  late final _tutorialSteps = [
    GuidedTourStep(
      targetKey: _tutorialButtonKey,
      title: 'Welcome to your field workspace',
      description:
          'Let\'s practice finding a sampling point, completing a soil test, and reviewing saved results. Use Next for the introduction, then tap the highlighted features to try them.',
      icon: Icons.waving_hand_outlined,
      tip: 'You can replay this tour anytime from Tutorial.',
    ),
    GuidedTourStep(
      targetKey: _locationTutorialKey,
      title: 'Check your GPS location',
      description:
          'The app requests location access and turns on GPS with your approval when it opens. This card shows your coordinates and GPS status. Use Refresh GPS if your location needs updating.',
      icon: Icons.my_location_rounded,
      tip: 'An open outdoor area usually gives a better GPS signal.',
    ),
    GuidedTourStep(
      targetKey: _bluetoothTutorialKey,
      title: 'Connect your soil sensor',
      description:
          'Power on your ESP32 soil sensor and keep it nearby. On Android, enable Bluetooth so the app can connect automatically. This icon turns green when connected.',
      icon: Icons.bluetooth_connected_rounded,
      tip: 'Check the connection before starting a hardware soil test.',
    ),
    GuidedTourStep(
      targetKey: _navigateTutorialKey,
      title: 'Find your sampling point',
      description:
          'Tap Navigate to begin. This is for testing only. Tap the map to pin a location, then we will guide you through completing your first soil test.',
      icon: Icons.navigation_outlined,
      tip:
          'Suggestion: choose a location near you so you are within 15 meters of the pin. You cannot start a soil test outside the 15-meter area.',
      actionLabel: 'Tap Navigate to continue.',
      onTargetTap: () => unawaited(_openTutorialNavigation()),
    ),
    GuidedTourStep(
      targetKey: _testSoilTutorialKey,
      title: 'Run and save a soil test',
      description:
          'Your first soil test is saved. Tap Test Soil to practice using this shortcut, review the readings and recommendation, and save another result.',
      icon: Icons.sensors_outlined,
      tip: 'Use Simulate to practice with sample readings for testing only.',
      actionLabel: 'Tap Test Soil to continue.',
      onTargetTap: () => unawaited(_openTutorialSoilTest()),
    ),
    GuidedTourStep(
      targetKey: _previousTestsTutorialKey,
      title: 'Review your saved results',
      description:
          'Tap Previous Tests and open the result you just saved. Review its readings and mangrove recommendation to finish the tutorial. You can also search your saved tests by date.',
      icon: Icons.history_rounded,
      tip: 'You\'re ready to explore. Tutorial is always here if you need it.',
      actionLabel: 'Tap Previous Tests to continue.',
      onTargetTap: () => unawaited(_openTutorialPreviousTests()),
    ),
  ];

  @override
  void initState() {
    super.initState();
    SoilSyncService.shared.addListener(_handleSyncStatus);
    SoilSyncService.shared.start(widget.user);
    _fieldTutorial.addListener(_handleTutorialChange);
    _locationService.addListener(_handleLocationUpdate);
    _handleLocationUpdate();
    unawaited(_locationService.startAutomaticTracking());
    _samplingPointSubscription = FieldDataStore.samplingPointUpdates.listen(
      _handleSamplingPointUpdate,
    );
    unawaited(_loadUnreadSamplingPointCount());
    unawaited(_initializeTutorial());
  }

  @override
  void dispose() {
    SoilSyncService.shared.removeListener(_handleSyncStatus);
    SoilSyncService.shared.stop();
    _fieldTutorial.removeListener(_handleTutorialChange);
    _fieldTutorial.dispose();
    _locationService.removeListener(_handleLocationUpdate);
    unawaited(_samplingPointSubscription.cancel());
    _homeScrollController.dispose();
    super.dispose();
  }

  Future<void> _initializeTutorial() async {
    final shouldShow = await TutorialProgress.shouldShow(widget.user);
    if (!mounted) return;
    if (shouldShow && !_tutorialOpenedThisVisit) {
      _startTutorial();
    }
  }

  void _startTutorial() {
    if (_isTutorialVisible) return;
    setState(() {
      _tutorialOpenedThisVisit = true;
      _isTutorialVisible = true;
      _tutorialHomeStepIndex = 0;
      _tutorialRouteOpen = false;
    });
    _fieldTutorial.start();
    unawaited(TutorialProgress.markSeen(widget.user));
  }

  void _closeTutorial() {
    if (!mounted || !_isTutorialVisible) return;
    setState(() => _isTutorialVisible = false);
    if (!_tutorialRouteOpen && _currentPosition == null) {
      unawaited(_locationService.refresh());
    }
    if (_homeScrollController.hasClients) {
      unawaited(
        _homeScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _handleTutorialChange() {
    if (!mounted) return;
    if (!_fieldTutorial.isActive) {
      _closeTutorial();
      return;
    }
    setState(() {
      if (_fieldTutorial.stage == FieldTutorialStage.openTestSoil) {
        _tutorialHomeStepIndex = 4;
      } else if (_fieldTutorial.stage == FieldTutorialStage.openPreviousTests ||
          _fieldTutorial.stage == FieldTutorialStage.reviewSavedTest) {
        _tutorialHomeStepIndex = 5;
      }
    });
  }

  Future<void> _openTutorialNavigation() async {
    if (_tutorialRouteOpen || !_fieldTutorial.isActive) return;
    AppNotifications.clear(context);
    setState(() => _tutorialRouteOpen = true);
    if (_fieldTutorial.stage == FieldTutorialStage.introduction ||
        _fieldTutorial.stage == FieldTutorialStage.savePin) {
      _fieldTutorial.advanceTo(FieldTutorialStage.pinLocation);
    }
    try {
      await _openNavigation(tutorial: _fieldTutorial);
    } finally {
      if (mounted) setState(() => _tutorialRouteOpen = false);
    }
  }

  Future<void> _openTutorialSoilTest() async {
    if (_tutorialRouteOpen ||
        !_fieldTutorial.isActive ||
        _fieldTutorial.stage != FieldTutorialStage.openTestSoil) {
      return;
    }
    AppNotifications.clear(context);
    setState(() => _tutorialRouteOpen = true);
    final area = _fieldTutorial.practiceArea;
    final position = _locationService.position;
    if (area == null ||
        position == null ||
        Geolocator.distanceBetween(
              position.latitude,
              position.longitude,
              area.latitude,
              area.longitude,
            ) >
            15) {
      try {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Return to your practice pin'),
            content: Text(
              'You need a GPS location within 15 meters of your practice pin to start. Move closer, refresh GPS, then tap Test Soil again.',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  unawaited(_locationService.refresh());
                  Navigator.of(context).pop();
                },
                child: Text('Refresh GPS'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('OK'),
              ),
            ],
          ),
        );
      } finally {
        if (mounted) setState(() => _tutorialRouteOpen = false);
      }
      return;
    }
    _fieldTutorial.advanceTo(FieldTutorialStage.soilReadings);
    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SoilTestScreen(
            area: area,
            isTemporaryHardwareTest: true,
            tutorial: _fieldTutorial,
          ),
        ),
      );
    } finally {
      if (mounted) {
        if (_fieldTutorial.isActive &&
            _fieldTutorial.stage != FieldTutorialStage.openPreviousTests) {
          _fieldTutorial.advanceTo(FieldTutorialStage.openTestSoil);
        }
        setState(() => _tutorialRouteOpen = false);
      }
    }
  }

  Future<void> _openTutorialPreviousTests() async {
    if (_tutorialRouteOpen || !_fieldTutorial.isActive) return;
    AppNotifications.clear(context);
    setState(() => _tutorialRouteOpen = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _PreviousTestsScreen(
            tutorial: _fieldTutorial,
            ownerEmail: widget.user.email,
          ),
        ),
      );
    } finally {
      if (mounted) {
        if (_fieldTutorial.isActive) {
          _fieldTutorial.advanceTo(FieldTutorialStage.openPreviousTests);
        }
        setState(() => _tutorialRouteOpen = false);
      }
    }
  }

  Future<void> _loadUnreadSamplingPointCount() async {
    final count = await FieldDataStore.unreadSamplingPointCount(
      ownerEmail: widget.user.email,
    );
    if (!mounted) return;
    setState(() => _unreadSamplingPointCount = count);
  }

  void _handleSamplingPointUpdate(SamplingPointUpdate update) {
    if (!mounted ||
        (update.ownerEmail != null &&
            update.ownerEmail != widget.user.email.trim().toLowerCase())) {
      return;
    }
    setState(() => _unreadSamplingPointCount = update.unreadCount);
    if (update.newAreas.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showSamplingPointNotice(update.newAreas.length);
    });
  }

  void _showSampleSamplingPointNotice() {
    setState(() {
      if (_unreadSamplingPointCount == 0) {
        _unreadSamplingPointCount = 1;
      }
    });
    _showSamplingPointNotice(1, isSample: true);
  }

  void _showSamplingPointNotice(int receivedCount, {bool isSample = false}) {
    final pointLabel = receivedCount == 1 ? 'point' : 'points';
    final message = isSample
        ? 'Sample notification: new sampling point received.'
        : 'New sampling $pointLabel received. Open Navigate to view it.';
    AppNotifications.show(
      context,
      message: message,
      duration: const Duration(seconds: 2),
      icon: Icons.add_location_alt_rounded,
    );
  }

  void _handleLocationUpdate() {
    if (!mounted) return;
    setState(() {
      _currentPosition = _locationService.position;
      _isLocationLoading = _locationService.isLoading;
      _locationStatus = _locationService.status;
    });
  }

  void _signOut() {
    if (_isSigningOut) return;
    final sessionExpired = SoilSyncService.shared.status.authenticationRequired;
    setState(() => _isSigningOut = true);
    final sessionCleared = _clearSessionForSignOut();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => AppLoadingScreen(
          message: sessionExpired
              ? 'Sign in again. Your readings are saved on this phone.'
              : 'Signing you out...',
          replaceAll: true,
          waitFor: sessionCleared,
          destinationBuilder: _loginDestination,
        ),
      ),
      (_) => false,
    );
  }

  Future<void> _clearSessionForSignOut() async {
    SoilSyncService.shared.stop();
    try {
      final token = await AuthSession.loadSyncToken(widget.user);
      await AuthSession.clear();
      if (token != null) unawaited(_revokeToken(token));
    } on Object {
      // Local storage errors must never trap a user on the signed-in screen.
    }
  }

  Future<void> _revokeToken(String token) async {
    final api = AuthApi();
    try {
      await api.logout(token);
    } finally {
      api.close();
    }
  }

  void _handleSyncStatus() {
    if (!mounted || _isSigningOut) return;
    if (SoilSyncService.shared.status.authenticationRequired) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_isSigningOut &&
            ModalRoute.of(context)?.isCurrent == true &&
            SoilSyncService.shared.status.authenticationRequired) {
          _signOut();
        }
      });
    }
  }

  static Widget _loginDestination(BuildContext context) => const LoginScreen();

  void _showComingSoon(String feature) {
    AppNotifications.show(
      context,
      message: '$feature will be available in the field module.',
      backgroundColor: app.themedColor(context, app.appBark),
      duration: const Duration(seconds: 4),
    );
  }

  void _handleQuickAction(String feature) {
    if (feature == 'Monitoring') {
      Navigator.of(context)
          .push<void>(
            MaterialPageRoute(builder: (_) => const MonitoringScreen()),
          )
          .then((_) => _handleSyncStatus());
      return;
    }
    if (feature == 'Navigate') {
      unawaited(_openNavigation());
      return;
    }

    if (feature == 'Test Soil') {
      Navigator.of(context)
          .push<void>(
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
          )
          .then((_) => _handleSyncStatus());
      return;
    }

    if (feature == 'Previous Tests') {
      Navigator.of(context)
          .push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  _PreviousTestsScreen(ownerEmail: widget.user.email),
            ),
          )
          .then((_) => _handleSyncStatus());
      return;
    }

    _showComingSoon(feature);
  }

  Future<void> _openNavigation({FieldTutorialController? tutorial}) async {
    try {
      await FieldDataStore.markSamplingPointsSeen(
        ownerEmail: widget.user.email,
      );
      if (!mounted) return;
      setState(() => _unreadSamplingPointCount = 0);
    } on Object {
      // A failed badge update must not prevent opening the navigation screen.
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            NavigationScreen(tutorial: tutorial, ownerEmail: widget.user.email),
      ),
    );
    _handleSyncStatus();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ExcludeSemantics(
          excluding: _isTutorialVisible,
          child: AbsorbPointer(
            absorbing: _isTutorialVisible,
            child: _buildDashboard(context),
          ),
        ),
        if (_isTutorialVisible && !_tutorialRouteOpen)
          Positioned.fill(
            child: GuidedTourOverlay(
              key: ValueKey(_fieldTutorial.stage),
              steps: _tutorialSteps,
              initialStepIndex: _tutorialHomeStepIndex,
              allowBack:
                  _fieldTutorial.stage == FieldTutorialStage.introduction,
              onStepChanged: (index) => _tutorialHomeStepIndex = index,
              onFinish: _fieldTutorial.skip,
              onSkip: _fieldTutorial.skip,
            ),
          ),
      ],
    );
  }

  Widget _buildDashboard(BuildContext context) {
    return Scaffold(
      backgroundColor: app.themedColor(context, app.appPaper),
      body: Material(
        color: app.themedColor(context, app.appPaper),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, _) {
              return SingleChildScrollView(
                controller: _homeScrollController,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _HomeHeader(
                          user: widget.user,
                          onSignOut: _isSigningOut ? null : _signOut,
                          bluetoothTutorialKey: _bluetoothTutorialKey,
                        ),
                        const SizedBox(height: _sectionSpacing),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Your fieldwork, step by step',
                                style: TextStyle(
                                  color: app.themedColor(
                                    context,
                                    app.appMutedOlive,
                                  ),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? 'Switch to light mode'
                                  : 'Switch to dark mode',
                              onPressed: () => unawaited(
                                ThemePreference.shared.setDarkMode(
                                  Theme.of(context).brightness !=
                                      Brightness.dark,
                                ),
                              ),
                              iconSize: 14,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 28,
                              ),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(28, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Theme.of(context).brightness == Brightness.dark
                                    ? Icons.light_mode_outlined
                                    : Icons.dark_mode_outlined,
                              ),
                            ),
                            const SizedBox(width: 4),
                            OutlinedButton.icon(
                              key: _tutorialButtonKey,
                              onPressed: _startTutorial,
                              icon: Icon(Icons.help_outline_rounded, size: 15),
                              label: Text('Tutorial'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: app.themedColor(
                                  context,
                                  app.appLeaf,
                                ),
                                side: BorderSide(
                                  color: app.themedColor(context, app.appSage),
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.standard,
                                textStyle: TextStyle(
                                  fontFamily: app.appFontSans,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: _sectionSpacing),
                        _MissionSummary(user: widget.user),
                        const SizedBox(height: _sectionSpacing),
                        KeyedSubtree(
                          key: _locationTutorialKey,
                          child: _LocationCard(
                            position: _currentPosition,
                            status: _locationStatus,
                            isLoading: _isLocationLoading,
                            onRetry: () =>
                                unawaited(_locationService.refresh()),
                          ),
                        ),
                        const SizedBox(height: _sectionSpacing),
                        QuickActions(
                          onTap: _handleQuickAction,
                          navigateNotificationCount: _unreadSamplingPointCount,
                          onPreviewNotification: _showSampleSamplingPointNotice,
                          tutorialTargetKeys: {
                            'Navigate': _navigateTutorialKey,
                            'Test Soil': _testSoilTutorialKey,
                            'Previous Tests': _previousTestsTutorialKey,
                          },
                        ),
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
  const _HomeHeader({
    required this.user,
    required this.onSignOut,
    required this.bluetoothTutorialKey,
  });

  final UserProfile user;
  final VoidCallback? onSignOut;
  final GlobalKey bluetoothTutorialKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appPaper).withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: app.themedColor(context, app.appSage)),
        boxShadow: [
          BoxShadow(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.08),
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
              color: app.themedColor(context, app.appPaper),
              shape: BoxShape.circle,
              border: Border.all(
                color: app.themedColor(context, app.appMutedOlive),
                width: 1.2,
              ),
            ),
            child: ClipOval(
              child: Image.asset(
                AppAssets.logoBadge,
                fit: BoxFit.contain,
                cacheWidth: AppImageCache.logoBadge,
                errorBuilder: (_, _, _) => Icon(
                  Icons.eco,
                  color: app.themedColor(context, app.appLeaf),
                ),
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
                    color: app
                        .themedColor(context, app.appBark)
                        .withValues(alpha: 0.68),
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
                  style: TextStyle(
                    color: app.themedColor(context, app.appLeaf),
                    fontFamily: app.appFontSerif,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
              ],
            ),
          ),
          KeyedSubtree(
            key: bluetoothTutorialKey,
            child: const _HomeBluetoothIndicator(),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: 'Sign out',
            onPressed: onSignOut,
            style: IconButton.styleFrom(
              backgroundColor: app.themedColor(context, app.appSage),
              foregroundColor: app.themedColor(context, app.appBark),
              fixedSize: const Size(40, 40),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: Icon(Icons.logout_rounded, size: 18),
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

class _HomeBluetoothIndicator extends StatelessWidget {
  const _HomeBluetoothIndicator();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: SoilBleService.shared.bluetoothEnabled,
    builder: (context, enabled, _) {
      final color = enabled
          ? app.themedColor(context, app.appLeaf)
          : app.themedColor(context, app.appMutedOlive);
      final label = enabled ? 'Bluetooth is on' : 'Bluetooth is off';
      return Semantics(
        label: label,
        liveRegion: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              enabled
                  ? Icons.bluetooth_rounded
                  : Icons.bluetooth_disabled_rounded,
              color: color,
              size: 22,
            ),
          ),
        ),
      );
    },
  );
}

class _MissionSummary extends StatefulWidget {
  const _MissionSummary({required this.user});

  final UserProfile user;

  @override
  State<_MissionSummary> createState() => _MissionSummaryState();
}

class _MissionSummaryState extends State<_MissionSummary> {
  static const _backgroundMessages = [
    'Protecting clear coastal waters',
    'Rooted in resilient coastlines',
    'Mangroves shelter our shores',
    'Protecting vital waterways',
    'Exploring mangrove habitats',
    'Healthy roots, thriving waters',
    'Life above and below the water',
  ];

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
    final backgroundMessage = _backgroundMessages[_backgroundIndex];

    return Container(
      height: 176,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appPaper),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: app.themedColor(context, app.appSage).withValues(alpha: 0.7),
        ),
        boxShadow: [
          BoxShadow(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.12),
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
              duration: const Duration(milliseconds: 900),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInOutCubic,
              transitionBuilder: (child, animation) =>
                  FadeTransition(opacity: animation, child: child),
              child: Image.asset(
                AppAssets.dashboardBackgrounds[_backgroundIndex],
                key: ValueKey(_backgroundIndex),
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                cacheWidth: AppImageCache.missionBackground,
                errorBuilder: (_, _, _) =>
                    Container(color: app.themedColor(context, app.appSage)),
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
                    app
                        .themedColor(context, app.appBark)
                        .withValues(alpha: 0.90),
                    app
                        .themedColor(context, app.appBark)
                        .withValues(alpha: 0.70),
                    app
                        .themedColor(context, app.appBark)
                        .withValues(alpha: 0.18),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _Pill(
                  icon: Icons.route_outlined,
                  label: 'Field Dashboard',
                  color: app.themedColor(context, app.appSage),
                ),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 900),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInOutCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.08),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: Text(
                    backgroundMessage,
                    key: ValueKey(backgroundMessage),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: app.themedColor(context, app.appPaper),
                      fontFamily: app.appFontSerif,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      height: 1.05,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Logged in as ${widget.user.email}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: app
                        .themedColor(context, app.appPaper)
                        .withValues(alpha: 0.74),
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
        color: app.themedColor(context, app.appPaper).withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: app.themedColor(context, app.appSand).withValues(alpha: 0.65),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: app
                      .themedColor(context, app.appLeaf)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: isLoading
                    ? Icon(
                        Icons.location_searching_rounded,
                        color: app.themedColor(context, app.appLeaf),
                        size: 17,
                      )
                    : Icon(
                        Icons.my_location,
                        color: app.themedColor(context, app.appLeaf),
                        size: 17,
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'GPS Location',
                      style: TextStyle(
                        color: app.themedColor(context, app.appBark),
                        fontFamily: app.appFontSerif,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: TextStyle(
                        color: hasPosition
                            ? app.themedColor(context, app.appLeaf)
                            : app
                                  .themedColor(context, app.appBark)
                                  .withValues(alpha: 0.58),
                        fontFamily: app.appFontSans,
                        fontSize: 10.5,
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
                  backgroundColor: app.themedColor(context, app.appPaper),
                  foregroundColor: app.themedColor(context, app.appBark),
                  fixedSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: Icon(Icons.refresh_rounded, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (hasPosition)
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          'Latitude: North ↕ South',
                          style: TextStyle(
                            color: app
                                .themedColor(context, app.appBark)
                                .withValues(alpha: 0.7),
                            fontFamily: app.appFontSans,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          'Longitude: East ↔ West',
                          style: TextStyle(
                            color: app
                                .themedColor(context, app.appBark)
                                .withValues(alpha: 0.7),
                            fontFamily: app.appFontSans,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 5),
                  child: Divider(height: 1),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: _GpsRow(
                        label: 'Latitude',
                        value: position!.latitude.toStringAsFixed(6),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _GpsRow(
                        label: 'Longitude',
                        value: position!.longitude.toStringAsFixed(6),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _GpsRow(label: 'Location', value: place!),
              ],
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: app.themedColor(context, app.appPaper),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: app
                      .themedColor(context, app.appSage)
                      .withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                'Keep GPS enabled so sampling points can be matched with field data.',
                style: TextStyle(
                  color: app
                      .themedColor(context, app.appBark)
                      .withValues(alpha: 0.72),
                  fontFamily: app.appFontSans,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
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
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: app.themedColor(context, app.appPaper),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: app.themedColor(context, app.appSage).withValues(alpha: 0.38),
        ),
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: app
                  .themedColor(context, app.appBark)
                  .withValues(alpha: 0.62),
              fontFamily: app.appFontSans,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: app.themedColor(context, app.appBark),
                fontFamily: app.appFontSans,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviousTestsScreen extends StatefulWidget {
  const _PreviousTestsScreen({this.tutorial, this.ownerEmail});

  final FieldTutorialController? tutorial;
  final String? ownerEmail;

  @override
  State<_PreviousTestsScreen> createState() => _PreviousTestsScreenState();
}

class _PreviousTestsScreenState extends State<_PreviousTestsScreen> {
  DateTime? _selectedDate;
  bool _isLinking = false;
  final _savedTestTutorialKey = GlobalKey();
  late final bool _usesTutorialLayout = widget.tutorial?.isActive == true;
  late Future<List<SoilTestRecord>> _testsFuture = _loadTests();

  Future<List<SoilTestRecord>> _loadTests() => FieldDataStore.loadTests().then(
    (records) => records
        .where(
          (record) =>
              record.ownerEmail == null ||
              widget.ownerEmail == null ||
              record.ownerEmail!.toLowerCase() ==
                  widget.ownerEmail!.trim().toLowerCase(),
        )
        .toList(),
  );

  late final _tutorialSteps = [
    GuidedTourStep(
      targetKey: _savedTestTutorialKey,
      title: 'Find the test you just saved',
      description:
          'Tap your highlighted practice test to open its readings and mangrove recommendation.',
      icon: Icons.history_rounded,
      tip: 'You can search by date to find earlier tests after the tutorial.',
      allowTargetInteraction: true,
      actionLabel: 'Tap your saved practice test to continue.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    widget.tutorial?.addListener(_handleTutorialUpdate);
    SoilSyncService.shared.addListener(_refreshTests);
  }

  @override
  void dispose() {
    widget.tutorial?.removeListener(_handleTutorialUpdate);
    SoilSyncService.shared.removeListener(_refreshTests);
    super.dispose();
  }

  void _refreshTests() {
    if (mounted) {
      setState(() {
        _testsFuture = _loadTests();
      });
    }
  }

  void _handleTutorialUpdate() {
    if (mounted) setState(() {});
  }

  void _skipTutorial() => widget.tutorial?.skip();

  Widget _savedRecord(SoilTestRecord record) {
    final canLink =
        widget.tutorial?.isActive != true &&
        record.pointId == null &&
        record.syncedAt == null &&
        widget.ownerEmail != null &&
        record.ownerEmail != null &&
        record.ownerEmail!.trim().toLowerCase() ==
            widget.ownerEmail!.trim().toLowerCase();
    return _TestRecordTile(
      record: record,
      onLink: canLink ? () => _linkSavedTest(record) : null,
      linking: _isLinking,
    );
  }

  Future<void> _linkSavedTest(SoilTestRecord record) async {
    if (_isLinking) return;
    setState(() => _isLinking = true);
    try {
      final owner = widget.ownerEmail!;
      var areas = await FieldDataStore.loadAreas(ownerEmail: owner);
      if (!areas.any((area) => area.pointId != null)) {
        await SoilSyncService.shared.syncNow();
        areas = await FieldDataStore.loadAreas(ownerEmail: owner);
      }
      if (!mounted) return;
      final assigned = areas.where((area) => area.pointId != null).toList();
      if (assigned.isEmpty) {
        final status = SoilSyncService.shared.status;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('No website points available'),
            content: Text(
              status.lastError ??
                  status.assignmentsError ??
                  'Open Navigate and download your assigned points, then return here. Your saved reading is kept on this phone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }
      SamplingArea? selected;
      final point = await showDialog<SamplingArea>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            scrollable: true,
            title: const Text('Choose original website point'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Select the point where this reading was taken. Linking and syncing uses that point’s one reading slot.',
                  ),
                  const SizedBox(height: 12),
                  for (final area in assigned)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(area.name),
                      subtitle: Text(
                        '${area.latitude.toStringAsFixed(6)}, ${area.longitude.toStringAsFixed(6)}',
                      ),
                      trailing: Icon(
                        selected == area
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                      ),
                      onTap: () => setDialogState(() => selected = area),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(context, selected),
                child: const Text('Link and sync'),
              ),
            ],
          ),
        ),
      );
      if (point == null || !mounted) return;
      await FieldDataStore.linkTestToPoint(
        ownerEmail: owner,
        recordId: record.id,
        pointId: point.pointId!,
      );
      if (!mounted) return;
      _refreshTests();
      unawaited(SoilSyncService.shared.syncNow());
      AppNotifications.show(
        context,
        message:
            'Reading linked. Sync will retry automatically while the app is open.',
      );
    } on StateError catch (error) {
      if (mounted) {
        AppNotifications.show(context, message: error.message.toString());
      }
    } on Object {
      if (mounted) {
        AppNotifications.show(
          context,
          message:
              'Could not link the reading. Your saved measurements are kept on this phone.',
        );
      }
    } finally {
      if (mounted) setState(() => _isLinking = false);
    }
  }

  Future<void> _reviewTutorialTest(SoilTestRecord record) async {
    final tutorial = widget.tutorial;
    if (tutorial == null ||
        !tutorial.isActive ||
        tutorial.stage != FieldTutorialStage.openPreviousTests ||
        record.id != tutorial.lastSavedTestId) {
      return;
    }
    tutorial.advanceTo(FieldTutorialStage.reviewSavedTest);
    final finished = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: app.themedColor(context, app.appPaper),
      builder: (_) =>
          _TutorialTestResultSheet(record: record, tutorial: tutorial),
    );
    if (!mounted) return;
    if (finished == true) {
      Navigator.of(context).pop();
    } else if (tutorial.isActive) {
      tutorial.advanceTo(FieldTutorialStage.openPreviousTests);
    }
  }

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

  Widget _practiceTest(SoilTestRecord record) {
    if (widget.tutorial?.isActive != true) {
      return _savedRecord(record);
    }
    return KeyedSubtree(
      key: _savedTestTutorialKey,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('tutorial_saved_test'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => _reviewTutorialTest(record),
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              border: Border.all(
                color: app.themedColor(context, app.appLeaf),
                width: 2,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Tap to review your practice test',
                    style: TextStyle(
                      color: app.themedColor(context, app.appLeaf),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                _TestRecordTile(record: record),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _recordList(
    List<SoilTestRecord> records,
    SoilTestRecord? practiceRecord,
  ) {
    if (!_usesTutorialLayout || practiceRecord == null) {
      return ListView.separated(
        padding: const EdgeInsets.only(bottom: 6),
        itemCount: records.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, index) => _savedRecord(records[index]),
      );
    }
    final remainingRecords = records
        .where((record) => record.id != practiceRecord.id)
        .toList();
    return CustomScrollView(
      slivers: [
        // Mount the required practice target even while older rows stay lazy.
        SliverToBoxAdapter(child: _practiceTest(practiceRecord)),
        if (remainingRecords.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.only(top: 10, bottom: 6),
            sliver: SliverList.separated(
              itemCount: remainingRecords.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, index) => _savedRecord(remainingRecords[index]),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: app.themedColor(context, app.appPaper),
      appBar: AppBar(title: const Text('Previous Tests')),
      body: SafeArea(
        top: false,
        child: FutureBuilder<List<SoilTestRecord>>(
          future: _testsFuture,
          builder: (context, snapshot) {
            final records = snapshot.data ?? [];
            final filteredRecords = records.where(_matchesDate).toList();
            SoilTestRecord? practiceRecord;
            for (final record in filteredRecords) {
              if (record.id == widget.tutorial?.lastSavedTestId) {
                practiceRecord = record;
                break;
              }
            }
            final tutorial = widget.tutorial;
            final guiding =
                tutorial != null &&
                tutorial.isActive &&
                tutorial.stage == FieldTutorialStage.openPreviousTests &&
                practiceRecord != null;
            return Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: app
                                  .themedColor(context, app.appLeaf)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.history_rounded,
                              color: app.themedColor(context, app.appLeaf),
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              'Saved locally on this phone',
                              style: TextStyle(
                                color: app.themedColor(
                                  context,
                                  app.appMutedOlive,
                                ),
                                fontFamily: app.appFontSans,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (snapshot.connectionState == ConnectionState.done)
                            _TestCount(count: filteredRecords.length),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Divider(
                        color: app
                            .themedColor(context, app.appSage)
                            .withValues(alpha: 0.55),
                        height: 1,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _selectDate,
                              icon: Icon(
                                Icons.calendar_month_outlined,
                                size: 18,
                              ),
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
                              onPressed: () =>
                                  setState(() => _selectedDate = null),
                              icon: Icon(Icons.close_rounded),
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
                                child: _NoTestsForDate(date: _selectedDate!),
                              )
                            : _recordList(filteredRecords, practiceRecord),
                      ),
                    ],
                  ),
                ),
                if (guiding)
                  Positioned.fill(
                    child: GuidedTourOverlay(
                      steps: _tutorialSteps,
                      allowBack: false,
                      onFinish: _skipTutorial,
                      onSkip: _skipTutorial,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TutorialTestResultSheet extends StatefulWidget {
  const _TutorialTestResultSheet({
    required this.record,
    required this.tutorial,
  });

  final SoilTestRecord record;
  final FieldTutorialController tutorial;

  @override
  State<_TutorialTestResultSheet> createState() =>
      _TutorialTestResultSheetState();
}

class _TutorialTestResultSheetState extends State<_TutorialTestResultSheet> {
  final _resultTutorialKey = GlobalKey();
  final _finishTutorialKey = GlobalKey();
  bool _reviewExplained = false;

  late final _tutorialSteps = [
    GuidedTourStep(
      targetKey: _resultTutorialKey,
      title: 'Review your practice result',
      description:
          'Check the six soil readings and the mangrove recommendation you saved. Simulated tests are labeled so you can recognize practice results.',
      icon: Icons.assignment_turned_in_outlined,
      tip: 'Tap Next when you are ready to finish.',
    ),
    GuidedTourStep(
      targetKey: _finishTutorialKey,
      title: 'Finish your field tutorial',
      description:
          'You saved a test through Navigate and another through Test Soil, then opened your saved result. Tap Finish tutorial to return to your field workspace.',
      icon: Icons.check_circle_outline,
      tip: 'Replay these steps anytime from Tutorial on the home screen.',
      allowTargetInteraction: true,
      actionLabel: 'Tap Finish tutorial to complete your practice.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    widget.tutorial.addListener(_handleTutorialUpdate);
  }

  @override
  void dispose() {
    widget.tutorial.removeListener(_handleTutorialUpdate);
    super.dispose();
  }

  void _handleTutorialUpdate() {
    if (mounted) setState(() {});
  }

  void _closeResult() {
    if (widget.tutorial.isActive) {
      if (!_reviewExplained) return;
      widget.tutorial.completeReview(widget.record.id);
      Navigator.of(context).pop(true);
      return;
    }
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final guiding = widget.tutorial.isActive;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Saved practice result',
                    style: TextStyle(
                      color: app.themedColor(context, app.appBark),
                      fontFamily: app.appFontSerif,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 16),
                  KeyedSubtree(
                    key: _resultTutorialKey,
                    child: _TestRecordTile(record: widget.record),
                  ),
                  const SizedBox(height: 16),
                  KeyedSubtree(
                    key: _finishTutorialKey,
                    child: FilledButton.icon(
                      key: const ValueKey('tutorial_finish'),
                      onPressed: guiding && !_reviewExplained
                          ? null
                          : _closeResult,
                      icon: Icon(Icons.check_circle_outline),
                      label: Text(guiding ? 'Finish tutorial' : 'Close result'),
                    ),
                  ),
                ],
              ),
            ),
            if (guiding)
              Positioned.fill(
                child: GuidedTourOverlay(
                  steps: _tutorialSteps,
                  allowBack: false,
                  onStepChanged: (index) {
                    if (mounted) {
                      setState(() => _reviewExplained = index == 1);
                    }
                  },
                  onFinish: widget.tutorial.skip,
                  onSkip: widget.tutorial.skip,
                ),
              ),
          ],
        ),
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
      color: app.themedColor(context, app.appSage).withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      '$count ${count == 1 ? 'test' : 'tests'}',
      style: TextStyle(
        color: app.themedColor(context, app.appBark),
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
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.assignment_outlined,
          color: app.themedColor(context, app.appMutedOlive),
          size: 40,
        ),
        SizedBox(height: 10),
        Text(
          'No previous tests saved',
          style: TextStyle(
            color: app.themedColor(context, app.appBark),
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
            color: app.themedColor(context, app.appMutedOlive),
            fontFamily: app.appFontSans,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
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
          Icon(
            Icons.event_busy_outlined,
            color: app.themedColor(context, app.appMutedOlive),
            size: 40,
          ),
          const SizedBox(height: 10),
          Text(
            'No tests on this date',
            style: TextStyle(
              color: app.themedColor(context, app.appBark),
              fontFamily: app.appFontSans,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'No saved soil tests match $label.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: app.themedColor(context, app.appMutedOlive),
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
  const _TestRecordTile({
    required this.record,
    this.onLink,
    this.linking = false,
  });

  final SoilTestRecord record;
  final VoidCallback? onLink;
  final bool linking;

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
            ? app.themedColor(context, app.appLeaf).withValues(alpha: 0.07)
            : app.themedColor(context, app.appPaper),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color:
              (hasRecommendation
                      ? app.themedColor(context, app.appLeaf)
                      : app.themedColor(context, app.appSage))
                  .withValues(alpha: 0.48),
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
                  color:
                      (hasRecommendation
                              ? app.themedColor(context, app.appLeaf)
                              : app.themedColor(context, app.appSand))
                          .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  hasRecommendation
                      ? Icons.eco_rounded
                      : Icons.info_outline_rounded,
                  color: hasRecommendation
                      ? app.themedColor(context, app.appLeaf)
                      : app.themedColor(context, app.appBark),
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
                      style: TextStyle(
                        color: app.themedColor(context, app.appBark),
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
                        color: app
                            .themedColor(context, app.appBark)
                            .withValues(alpha: 0.66),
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
                  color: app.themedColor(context, app.appMutedOlive),
                  fontFamily: app.appFontSans,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            record.syncError != null
                ? 'Needs attention: ${record.syncError}'
                : record.pointId == null
                ? 'Saved on this phone only'
                : record.syncedAt != null
                ? 'Synced to website'
                : 'Waiting to sync',
          ),
          if (record.pointId == null) ...[
            const Text('No website point is linked to this reading.'),
            if (onLink != null)
              TextButton.icon(
                key: ValueKey('link_reading_${record.id}'),
                onPressed: linking ? null : onLink,
                icon: const Icon(Icons.link),
                label: const Text('Link to website point'),
              ),
          ],
          const SizedBox(height: 8),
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
                color: app
                    .themedColor(context, app.appBark)
                    .withValues(alpha: 0.64),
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
      color: app.themedColor(context, app.appPaper).withValues(alpha: 0.82),
      borderRadius: BorderRadius.circular(7),
      border: Border.all(
        color: app.themedColor(context, app.appSage).withValues(alpha: 0.36),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: app
                .themedColor(context, app.appBark)
                .withValues(alpha: 0.55),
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
          style: TextStyle(
            color: app.themedColor(context, app.appBark),
            fontFamily: app.appFontSans,
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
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
          Icon(icon, color: app.themedColor(context, app.appBark), size: 15),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: app.themedColor(context, app.appBark),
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
