import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/app_theme.dart' as app;
import 'package:projectm/main.dart';
import 'package:projectm/services/theme_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('appearance persists and can be restored in a new session', () async {
    final preference = ThemePreference();
    await preference.load();
    expect(preference.mode, ThemeMode.light);
    await preference.setDarkMode(true);
    final restored = ThemePreference();
    await restored.load();
    expect(restored.mode, ThemeMode.dark);
    await restored.setDarkMode(false);
    await preference.load();
    expect(preference.mode, ThemeMode.light);
  });

  testWidgets('changing appearance updates the app theme', (tester) async {
    await ThemePreference.shared.load();
    await tester.pumpWidget(const MyApp());
    await ThemePreference.shared.setDarkMode(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(
      app.themedColor(context, app.appPaper),
      app.buildAppTheme(brightness: Brightness.dark).scaffoldBackgroundColor,
    );
    await ThemePreference.shared.setDarkMode(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(Theme.of(context).brightness, Brightness.light);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });
}
