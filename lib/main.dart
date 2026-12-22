import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart' as app;
import 'landing_page.dart';
import 'loading_screen.dart';
import 'log_in.dart';
import 'services/app_notifications.dart';
import 'services/device_access_requests.dart';
import 'services/location_service.dart';
import 'services/soil_ble_service.dart';
import 'services/theme_preference.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemePreference.shared.load();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: app.appPaper,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: app.appPaper,
      systemNavigationBarDividerColor: app.appSage,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  final _notificationObserver = AppNotifications.createNavigatorObserver();
  bool _wasBackgrounded = false;
  bool _systemRequestBackgrounded = false;
  bool _bluetoothStarted = false;

  bool get _usesAutomaticBluetooth =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ThemePreference.shared.addListener(_handleThemeChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _usesAutomaticBluetooth) {
        unawaited(_startDeviceAccess());
      }
    });
  }

  void _handleThemeChange() {
    if (mounted) setState(() {});
  }

  Future<void> _startDeviceAccess() async {
    await LocationService.shared.startAutomaticTracking();
    if (mounted && !_wasBackgrounded && !_bluetoothStarted) {
      _bluetoothStarted = true;
      unawaited(SoilBleService.shared.startAutomaticConnection());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_usesAutomaticBluetooth) return;

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _wasBackgrounded = true;
        _systemRequestBackgrounded =
            _systemRequestBackgrounded || DeviceAccessRequests.isPending;
        LocationService.shared.pauseAutomaticTracking();
        SoilBleService.shared.pauseAutomaticConnection();
      case AppLifecycleState.resumed:
        if (_wasBackgrounded) {
          _wasBackgrounded = false;
          final retryRequests = !_systemRequestBackgrounded;
          _systemRequestBackgrounded = false;
          unawaited(_resumeDeviceAccess(retryRequests: retryRequests));
        }
      case AppLifecycleState.inactive:
        break;
    }
  }

  Future<void> _resumeDeviceAccess({required bool retryRequests}) async {
    await LocationService.shared.resumeAutomaticTracking(
      retryRequests: retryRequests,
    );
    if (mounted && !_wasBackgrounded) {
      if (_bluetoothStarted) {
        unawaited(
          SoilBleService.shared.resumeAutomaticConnection(
            retryRequests: retryRequests,
          ),
        );
      } else {
        _bluetoothStarted = true;
        unawaited(SoilBleService.shared.startAutomaticConnection());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ThemePreference.shared.removeListener(_handleThemeChange);
    unawaited(LocationService.shared.stopAutomaticTracking());
    if (_usesAutomaticBluetooth) {
      unawaited(SoilBleService.shared.stopAutomaticConnection());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Project M.A.N.G.R.O.V.E',
      color: app.appPaper,
      theme: app.buildAppTheme(),
      darkTheme: app.buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemePreference.shared.mode,
      builder: (context, child) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Theme.of(context).scaffoldBackgroundColor,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
            systemNavigationBarIconBrightness: dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: child!,
        );
      },
      navigatorObservers: [_notificationObserver],
      home: const AppStartupScreen(),
      routes: {
        // Reserved for future public entry and promotional flows.
        '/landing': (_) => const LandingScreen(),
        '/login': (_) => const LoginScreen(),
      },
    );
  }
}
