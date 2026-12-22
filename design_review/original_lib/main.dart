import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart' as app;
import 'landing_page.dart';
import 'loading_screen.dart';
import 'log_in.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Project M.A.N.G.R.O.V.E',
      color: app.appPaper,
      theme: app.buildAppTheme(),
      home: const AppStartupScreen(),
      routes: {
        '/landing': (_) => const LandingScreen(),
        '/login': (_) => const LoginScreen(),
      },
    );
  }
}
