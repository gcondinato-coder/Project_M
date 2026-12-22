import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/main.dart';
import 'package:projectm/quick_actions/quick_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> openLoginScreen(WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  testWidgets('Startup opens login fields', (WidgetTester tester) async {
    await openLoginScreen(tester);

    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Forgot password?'), findsNothing);
    expect(find.text('Sign In'), findsOneWidget);
  });

  testWidgets('Password visibility can be toggled', (
    WidgetTester tester,
  ) async {
    await openLoginScreen(tester);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();

    expect(find.byTooltip('Hide password'), findsOneWidget);
  });

  testWidgets('Navigate shows the unread sampling-point badge', (
    WidgetTester tester,
  ) async {
    var openedNavigate = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickActions(
            onTap: (feature) => openedNavigate = feature == 'Navigate',
            navigateNotificationCount: 1,
          ),
        ),
      ),
    );

    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('Navigate'));
    await tester.pump(const Duration(milliseconds: 220));

    expect(openedNavigate, isTrue);
  });
}
