import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/home_screen.dart';
import 'package:projectm/landing_page.dart';
import 'package:projectm/loading_screen.dart';
import 'package:projectm/log_in.dart';
import 'package:projectm/main.dart' show MyApp;
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/auth_session.dart';
import 'package:projectm/services/terms_acceptance.dart';
import 'package:projectm/services/tutorial_progress.dart';
import 'package:projectm/terms_and_conditions_screen.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';
import 'package:projectm/widgets/three_dot_loading.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/rejecting_preferences_store.dart';

const _demoUser = UserProfile(
  id: 1,
  roleId: 1,
  firstName: 'Local',
  lastName: 'User',
  email: 'field@example.com',
  accountStatus: 'active',
);

const _anotherUser = UserProfile(
  id: 1,
  roleId: 1,
  firstName: 'Another',
  lastName: 'User',
  email: 'another@example.com',
  accountStatus: 'active',
);

void main() {
  late GeolocatorPlatform originalGeolocator;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    originalGeolocator = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _DisabledLocationGeolocator();
  });

  tearDown(() {
    GeolocatorPlatform.instance = originalGeolocator;
  });

  Future<void> pumpFrames(WidgetTester tester) async {
    // The terms gate animates while its dialog is open, and Home has a
    // recurring summary timer. Keep pumps bounded on both screens.
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> openApp(WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await pumpFrames(tester);
  }

  Future<void> openLogin(WidgetTester tester) async {
    await openApp(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
  }

  Future<void> signIn(
    WidgetTester tester, {
    bool expectTerms = true,
    String? email,
  }) async {
    // Load the real agreement asset outside the fake clock before checking
    // the authorization controls.
    await tester.runAsync(() async {
      await rootBundle.loadString('assets/legal/terms_and_conditions.txt');
    });
    await tester.enterText(
      find.byType(TextFormField).first,
      email ?? _demoUser.email,
    );
    await tester.enterText(find.byType(TextFormField).last, 'field-password');
    await tester.tap(find.text('Sign In'));
    // A second tap before the next frame must not start another sign-in.
    await tester.tap(find.text('Sign In'));
    await tester.pump();

    expect(find.text('Signing in'), findsOneWidget);
    expect(find.byType(ThreeDotLoading), findsOneWidget);
    expect(find.byType(TermsAndConditionsDialog), findsNothing);
    expect(
      tester.widgetList<TextFormField>(find.byType(TextFormField)),
      everyElement(
        isA<TextFormField>().having(
          (field) => field.enabled,
          'enabled',
          isFalse,
        ),
      ),
    );

    // Local preview sign-in also leaves enough time to see its progress.
    await tester.pump(const Duration(milliseconds: 600));
    await pumpFrames(tester);
    expect(
      find.byType(TermsAndConditionsDialog),
      expectTerms ? findsOneWidget : findsNothing,
    );
    if (!expectTerms) {
      expect(find.byType(AppLoadingScreen), findsOneWidget);
      expect(find.text('Preparing your field workspace...'), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
    }
    expect(find.byType(HomeScreen), findsNothing);
  }

  Future<void> disposeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('launch shows loading, then login as the first destination', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.byType(AppStartupScreen), findsOneWidget);
    expect(find.text('Preparing your field workspace...'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(AppStartupScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(LandingScreen), findsNothing);
    expect(find.byType(TermsAcceptanceGate), findsNothing);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.byTooltip('Back'), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(LoginScreen))).canPop(),
      isFalse,
    );
    await disposeApp(tester);
  });

  testWidgets('remembered user with accepted terms opens Home on launch', (
    tester,
  ) async {
    await AuthSession.saveUser(_demoUser);
    await TermsAcceptance.accept(_demoUser);
    await TutorialProgress.markSeen(_demoUser);

    await tester.pumpWidget(const MyApp());
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));

    expect(find.byType(AppStartupScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(HomeScreen), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await pumpFrames(tester);

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(
      tester.widget<HomeScreen>(find.byType(HomeScreen)).user.email,
      _demoUser.email,
    );
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(TermsAcceptanceGate), findsNothing);
    expect(find.byType(LandingScreen), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(HomeScreen))).canPop(),
      isFalse,
    );
    await disposeApp(tester);
  });

  for (final keepSignedIn in [true, false]) {
    testWidgets(
      'Keep me signed in ${keepSignedIn ? 'checked resumes Home' : 'unchecked requires login'} after restart',
      (tester) async {
        await TutorialProgress.markSeen(_demoUser);
        await openLogin(tester);
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
        if (!keepSignedIn) {
          await tester.tap(find.byType(Checkbox));
          await tester.pump();
          expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
        }

        await signIn(tester);
        expect(await AuthSession.loadUser(), keepSignedIn ? isNotNull : isNull);
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Next'));
        await pumpFrames(tester);
        await tester.pump(const Duration(seconds: 2));
        await pumpFrames(tester);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);

        await disposeApp(tester);
        await openApp(tester);

        expect(
          find.byType(HomeScreen),
          keepSignedIn ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(LoginScreen),
          keepSignedIn ? findsNothing : findsOneWidget,
        );
        expect(find.byType(TermsAcceptanceGate), findsNothing);
        if (!keepSignedIn) {
          expect(
            tester.widgetList<TextFormField>(find.byType(TextFormField)),
            everyElement(
              isA<TextFormField>().having(
                (field) => field.controller!.text,
                'text',
                isEmpty,
              ),
            ),
          );
          await signIn(tester, expectTerms: false);
          await tester.pump(const Duration(seconds: 2));
          await pumpFrames(tester);
          expect(find.byType(HomeScreen), findsOneWidget);
          expect(find.byType(TermsAndConditionsDialog), findsNothing);
          expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);
        }
        await disposeApp(tester);
      },
    );
  }

  for (final keepSignedIn in [true, false]) {
    testWidgets(
      'first-login tutorial does not repeat after an interrupted ${keepSignedIn ? 'remembered' : 'unremembered'} session',
      (tester) async {
        expect(await TutorialProgress.shouldShow(_demoUser), isTrue);
        await openLogin(tester);
        if (!keepSignedIn) {
          await tester.tap(find.byType(Checkbox));
          await tester.pump();
        }

        await signIn(tester);
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Next'));
        await pumpFrames(tester);
        await tester.pump(const Duration(seconds: 2));
        await pumpFrames(tester);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(find.text('Step 1 of 6'), findsOneWidget);
        expect(await TutorialProgress.shouldShow(_demoUser), isFalse);

        // Close the app while the first step is still open, without finishing
        // or skipping the tutorial.
        await disposeApp(tester);
        await openApp(tester);
        if (!keepSignedIn) {
          expect(find.byType(LoginScreen), findsOneWidget);
          await signIn(tester, expectTerms: false);
          await tester.pump(const Duration(seconds: 2));
          await pumpFrames(tester);
        }

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byType(GuidedTourOverlay), findsNothing);
        expect(find.byType(TermsAndConditionsDialog), findsNothing);
        expect(await TutorialProgress.shouldShow(_demoUser), isFalse);

        await tester.tap(find.text('Tutorial'));
        await pumpFrames(tester);
        expect(find.byType(GuidedTourOverlay), findsOneWidget);
        expect(find.text('Step 1 of 6'), findsOneWidget);
        await disposeApp(tester);
      },
    );
  }

  for (final hasLegacyAcceptance in [false, true]) {
    testWidgets(
      'remembered user with ${hasLegacyAcceptance ? 'previously accepted terms opens Home' : 'missing acceptance must accept terms'}',
      (tester) async {
        await AuthSession.saveUser(_demoUser);
        await TutorialProgress.markSeen(_demoUser);
        if (hasLegacyAcceptance) {
          final preferences = await SharedPreferences.getInstance();
          await preferences.setBool(
            'terms.accepted.1.0.user.${_demoUser.id}',
            true,
          );
        }
        await tester.runAsync(() async {
          await rootBundle.loadString('assets/legal/terms_and_conditions.txt');
        });

        await openApp(tester);

        expect(
          find.byType(TermsAcceptanceGate),
          hasLegacyAcceptance ? findsNothing : findsOneWidget,
        );
        expect(
          find.byType(TermsAndConditionsDialog),
          hasLegacyAcceptance ? findsNothing : findsOneWidget,
        );
        expect(find.byType(LoginScreen), findsNothing);
        expect(
          find.byType(HomeScreen),
          hasLegacyAcceptance ? findsOneWidget : findsNothing,
        );
        expect(
          await TermsAcceptance.hasAccepted(_demoUser),
          hasLegacyAcceptance,
        );
        if (!hasLegacyAcceptance) {
          expect(
            tester
                .widget<FilledButton>(find.widgetWithText(FilledButton, 'Next'))
                .onPressed,
            isNull,
          );
        }
        await disposeApp(tester);
      },
    );
  }

  testWidgets('another account needs its own first terms acceptance', (
    tester,
  ) async {
    await TermsAcceptance.accept(_demoUser);
    await openLogin(tester);
    await signIn(tester, email: _anotherUser.email);

    expect(find.byType(TermsAcceptanceGate), findsOneWidget);
    expect(
      tester
          .widget<TermsAcceptanceGate>(find.byType(TermsAcceptanceGate))
          .user
          .id,
      _anotherUser.id,
    );
    expect(
      tester
          .widget<TermsAcceptanceGate>(find.byType(TermsAcceptanceGate))
          .user
          .email,
      _anotherUser.email,
    );
    expect(find.byType(TermsAndConditionsDialog), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);
    expect(await TermsAcceptance.hasAccepted(_anotherUser), isFalse);
    await disposeApp(tester);
  });

  testWidgets('a rejected remembered-session write still opens authorization', (
    tester,
  ) async {
    RejectingPreferencesStore.install();
    await openLogin(tester);

    await signIn(tester);

    expect(find.byType(TermsAndConditionsDialog), findsOneWidget);
    expect(await AuthSession.loadUser(), isNull);
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });

  testWidgets('a rejected terms write keeps the dialog open for retry', (
    tester,
  ) async {
    final store = RejectingPreferencesStore.install(rejectWrites: false);
    await openLogin(tester);
    await signIn(tester);
    // Reject only agreement storage; sign-in persistence has its own test.
    store.rejectWrites = true;
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    final next = find.widgetWithText(FilledButton, 'Next');

    await tester.tap(next);
    await pumpFrames(tester);

    expect(find.byType(TermsAndConditionsDialog), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isFalse);
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);
    expect(
      find.text('Could not record your agreement. Please try again.'),
      findsOneWidget,
    );

    store.rejectWrites = false;
    await tester.tap(next);
    await pumpFrames(tester);
    expect(find.byType(TermsAndConditionsDialog), findsNothing);
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);
    await disposeApp(tester);
  });

  for (final inactiveProfile in [false, true]) {
    testWidgets(
      '${inactiveProfile ? 'inactive' : 'malformed'} remembered profile requires login',
      (tester) async {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setString(
          'auth.remembered_profile.v1',
          inactiveProfile
              ? jsonEncode({
                  ..._demoUser.toJson(),
                  'account_status': 'inactive',
                })
              : '{invalid json',
        );
        await TermsAcceptance.accept(_demoUser);

        await openLogin(tester);

        expect(find.byType(HomeScreen), findsNothing);
        expect(find.byType(TermsAcceptanceGate), findsNothing);
        expect(await AuthSession.loadUser(), isNull);
        expect(preferences.containsKey('auth.remembered_profile.v1'), isFalse);
        await disposeApp(tester);
      },
    );
  }

  testWidgets('first sign-in accepts terms once and later sign-in skips them', (
    tester,
  ) async {
    await TutorialProgress.markSeen(_demoUser);
    await openLogin(tester);
    await signIn(tester);

    expect(find.text('Terms and Conditions'), findsOneWidget);
    final next = find.widgetWithText(FilledButton, 'Next');
    expect(tester.widget<FilledButton>(next).onPressed, isNull);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isFalse);

    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(tester.widget<FilledButton>(next).onPressed, isNotNull);

    await tester.tap(next);
    await pumpFrames(tester);

    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.text('Preparing your field workspace...'), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.byType(TermsAndConditionsDialog), findsNothing);
    expect(find.byType(LoginScreen), findsNothing);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);

    // Keep the workspace closed before the loader's two-second delay ends.
    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);

    await tester.pump(const Duration(milliseconds: 500));
    await pumpFrames(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(
      tester.widget<HomeScreen>(find.byType(HomeScreen)).user.email,
      _demoUser.email,
    );
    expect(
      Navigator.of(tester.element(find.byType(HomeScreen))).canPop(),
      isFalse,
    );
    await tester.tap(find.byTooltip('Sign out'));
    await pumpFrames(tester);
    await tester.pump(const Duration(seconds: 2));
    await pumpFrames(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(await AuthSession.loadUser(), isNull);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);

    await signIn(tester, expectTerms: false);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.byType(TermsAndConditionsDialog), findsNothing);

    await tester.pump(const Duration(milliseconds: 500));
    await pumpFrames(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(TermsAndConditionsDialog), findsNothing);
    expect(await TermsAcceptance.hasAccepted(_demoUser), isTrue);
    await disposeApp(tester);
  });

  testWidgets('sign out shows progress immediately and closes the session', (
    tester,
  ) async {
    await AuthSession.saveUser(_demoUser);
    await TutorialProgress.markSeen(_demoUser);
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(user: _demoUser)),
    );
    await pumpFrames(tester);

    final signOutPosition = tester.getCenter(find.byTooltip('Sign out'));
    await tester.tapAt(signOutPosition);
    await tester.tapAt(signOutPosition);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.text('Signing you out...'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    await pumpFrames(tester);
    expect(await AuthSession.loadUser(), isNull);
    expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(AppLoadingScreen))).canPop(),
      isFalse,
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);

    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    await tester.pump(const Duration(milliseconds: 500));
    await pumpFrames(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(LoginScreen))).canPop(),
      isFalse,
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).first)
          .controller!
          .text,
      isEmpty,
    );
    await disposeApp(tester);
    await openLogin(tester);
    expect(find.byType(HomeScreen), findsNothing);
    expect(await AuthSession.loadUser(), isNull);
    await disposeApp(tester);
  });

  testWidgets('sign out waits for session cleanup before returning to login', (
    tester,
  ) async {
    final sessionCleared = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: AppLoadingScreen(
          message: 'Signing you out...',
          replaceAll: true,
          waitFor: sessionCleared.future,
          destinationBuilder: (_) => const LoginScreen(),
        ),
      ),
    );

    await tester.pump(const Duration(seconds: 2));
    await pumpFrames(tester);
    expect(find.byType(AppLoadingScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    sessionCleared.complete();
    await pumpFrames(tester);
    await pumpFrames(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(AppLoadingScreen), findsNothing);
    expect(
      Navigator.of(tester.element(find.byType(LoginScreen))).canPop(),
      isFalse,
    );
    await disposeApp(tester);
  });

  for (final useSystemBack in [false, true]) {
    testWidgets(
      '${useSystemBack ? 'System Back' : 'Decline'} during authorization returns to login and clears the remembered user',
      (tester) async {
        await openLogin(tester);
        await signIn(tester);
        expect(await AuthSession.loadUser(), isNotNull);

        if (useSystemBack) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.text('Decline'));
        }
        await pumpFrames(tester);
        // Declining first closes the dialog, clears the session, and then
        // replaces its gate. Allow both route animations to finish.
        await pumpFrames(tester);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byType(TermsAcceptanceGate), findsNothing);
        expect(find.byType(AppLoadingScreen), findsNothing);
        expect(find.byType(HomeScreen), findsNothing);
        expect(find.byType(LandingScreen), findsNothing);
        expect(find.byTooltip('Back'), findsNothing);
        expect(await AuthSession.loadUser(), isNull);
        expect(await TermsAcceptance.hasAccepted(_demoUser), isFalse);
        expect(
          Navigator.of(tester.element(find.byType(LoginScreen))).canPop(),
          isFalse,
        );
        await disposeApp(tester);
      },
    );
  }

  testWidgets('landing remains available by route with its login link', (
    tester,
  ) async {
    await openLogin(tester);
    Navigator.of(
      tester.element(find.byType(LoginScreen)),
    ).pushNamed('/landing');
    await tester.pumpAndSettle();

    expect(find.byType(LandingScreen), findsOneWidget);
    expect(find.text('Log In'), findsWidgets);

    await tester.tap(find.text('Log In').first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(LandingScreen), findsOneWidget);
    await disposeApp(tester);
  });
}

class _DisabledLocationGeolocator extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => false;
}
