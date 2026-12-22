import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:projectm/app_theme.dart' as app;
import 'package:projectm/home_screen.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/navigation_screen.dart';
import 'package:projectm/services/location_service.dart';
import 'package:projectm/services/tutorial_progress.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _user = UserProfile(
  id: 4,
  roleId: 2,
  firstName: 'Field',
  lastName: 'User',
  email: 'field@example.com',
  accountStatus: 'active',
);

const _homeStepTitles = [
  'Welcome to your field workspace',
  'Check your GPS location',
  'Connect your soil sensor',
  'Find your sampling point',
  'Run and save a soil test',
  'Review your saved results',
];

void main() {
  late GeolocatorPlatform originalGeolocator;
  late _DisabledLocationGeolocator geolocator;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    originalGeolocator = GeolocatorPlatform.instance;
    geolocator = _DisabledLocationGeolocator();
    GeolocatorPlatform.instance = geolocator;
  });

  tearDown(() async {
    await LocationService.shared.stopAutomaticTracking();
    GeolocatorPlatform.instance = originalGeolocator;
  });

  Future<void> pumpTour(WidgetTester tester) async {
    // The tour measures its target after scrolling and the next layout frame.
    // Use bounded pumps because the dashboard has a recurring summary timer.
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> openHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: app.buildAppTheme(),
        home: const HomeScreen(user: _user),
      ),
    );
    await pumpTour(tester);
  }

  Future<void> disposeHome(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await LocationService.shared.stopAutomaticTracking();
  }

  testWidgets('first visit supports Back, Skip, and replay on a later visit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openHome(tester);

    expect(find.text(_homeStepTitles.first), findsOneWidget);
    expect(find.text('Step 1 of 6'), findsOneWidget);
    expect(find.text('Back'), findsNothing);
    expect(geolocator.serviceChecks, 1);

    await tester.tap(find.text('Next'));
    await pumpTour(tester);
    expect(find.text(_homeStepTitles[1]), findsOneWidget);
    expect(find.text('Step 2 of 6'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await pumpTour(tester);
    expect(find.text(_homeStepTitles.first), findsOneWidget);

    await tester.tap(find.text('Skip tour'));
    await pumpTour(tester);
    expect(find.byType(GuidedTourOverlay), findsNothing);
    expect(await TutorialProgress.shouldShow(_user), isFalse);
    expect(geolocator.serviceChecks, 2);

    await disposeHome(tester);
    await openHome(tester);
    expect(find.byType(GuidedTourOverlay), findsNothing);
    expect(geolocator.serviceChecks, 3);

    await tester.tap(find.text('Tutorial'));
    await pumpTour(tester);
    expect(find.text(_homeStepTitles.first), findsOneWidget);

    await tester.tap(find.text('Skip tour'));
    await pumpTour(tester);
    expect(find.byType(GuidedTourOverlay), findsNothing);
    expect(geolocator.serviceChecks, 4);
    await disposeHome(tester);
  });

  testWidgets('the tour requires opening Navigate before testing soil', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openHome(tester);

    for (var index = 0; index < 4; index++) {
      expect(find.text(_homeStepTitles[index]), findsOneWidget);
      expect(find.text('Step ${index + 1} of 6'), findsOneWidget);
      expect(geolocator.serviceChecks, 1);
      if (index < 3) {
        await tester.tap(find.text('Next'));
        await pumpTour(tester);
      }
    }

    expect(find.text('Next'), findsNothing);
    expect(find.text('Get started'), findsNothing);
    expect(find.text('Tap Navigate to continue.'), findsOneWidget);
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('guided-tour-target-action'))),
    );
    await pumpTour(tester);

    expect(find.byType(NavigationScreen), findsOneWidget);
    expect(find.textContaining('This is for testing only.'), findsOneWidget);
    expect(find.text('Run and save a soil test'), findsNothing);
    expect(find.text('Step 1 of 4'), findsOneWidget);
    await tester.tap(find.text('Skip tour'));
    await pumpTour(tester);
    await tester.pageBack();
    await pumpTour(tester);

    expect(find.byType(GuidedTourOverlay), findsNothing);
    expect(await TutorialProgress.shouldShow(_user), isFalse);
    // Leaving Navigate keeps the foreground GPS session instead of refreshing
    // it from the covered Home route.
    expect(geolocator.serviceChecks, 1);
    await disposeHome(tester);
    await openHome(tester);
    expect(find.byType(GuidedTourOverlay), findsNothing);
    await disposeHome(tester);
  });

  testWidgets('spotlight blocks the target button and background taps', (
    tester,
  ) async {
    final targetKey = GlobalKey();
    var backgroundTaps = 0;
    var finished = 0;
    var skipped = 0;

    await tester.pumpWidget(
      _overlayApp(
        steps: [
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Explore this feature',
            description: 'The highlighted feature is explained before use.',
            icon: Icons.navigation_outlined,
          ),
        ],
        background: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ElevatedButton(
              key: targetKey,
              onPressed: () => backgroundTaps++,
              child: const Text('Background action'),
            ),
          ),
        ),
        onFinish: () => finished++,
        onSkip: () => skipped++,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
    await tester.tapAt(const Offset(780, 580));
    await tester.pump();
    expect(backgroundTaps, 0);
    expect(finished, 0);
    expect(skipped, 0);

    await tester.tap(find.text('Get started'));
    await tester.pump();
    expect(finished, 1);
    expect(skipped, 0);
  });

  testWidgets('missing targets still allow reading and skipping the tour', (
    tester,
  ) async {
    var skipped = 0;
    await tester.pumpWidget(
      _overlayApp(
        steps: [
          GuidedTourStep(
            targetKey: GlobalKey(),
            title: 'Your next step',
            description: 'An explanation remains available without its target.',
            icon: Icons.help_outline,
          ),
        ],
        onFinish: () {},
        onSkip: () => skipped++,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your next step'), findsOneWidget);
    expect(find.text('Step 1 of 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Skip tour'));
    await tester.pump();
    expect(skipped, 1);
  });

  testWidgets(
    'the explanation follows a target that moves during the same step',
    (tester) async {
      final targetKey = GlobalKey();
      final steps = [
        GuidedTourStep(
          targetKey: targetKey,
          title: 'A moving feature',
          description: 'The explanation stays beside its highlighted feature.',
          icon: Icons.navigation_outlined,
        ),
      ];

      Widget scene(Alignment alignment) => _overlayApp(
        steps: steps,
        background: Align(
          alignment: alignment,
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ElevatedButton(
              key: targetKey,
              onPressed: () {},
              child: const Text('Feature'),
            ),
          ),
        ),
        onFinish: () {},
        onSkip: () {},
      );

      final card = find
          .ancestor(
            of: find.text('A moving feature'),
            matching: find.byType(Material),
          )
          .first;
      await tester.pumpWidget(scene(Alignment.topLeft));
      await tester.pumpAndSettle();
      final firstTarget = tester.getRect(find.byKey(targetKey));
      final firstCard = tester.getRect(card);
      expect(firstCard.top - firstTarget.bottom, inInclusiveRange(0, 40));

      await tester.pumpWidget(scene(Alignment.bottomLeft));
      await tester.pumpAndSettle();
      final movedTarget = tester.getRect(find.byKey(targetKey));
      final movedCard = tester.getRect(card);
      expect(movedTarget.top - movedCard.bottom, inInclusiveRange(0, 40));
      expect(find.text('Step 1 of 1'), findsOneWidget);
      expect(find.text('Get started').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow screens with large text keep completion reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var finished = false;

    await tester.pumpWidget(
      _overlayApp(
        textScaler: TextScaler.linear(2),
        steps: [
          GuidedTourStep(
            targetKey: GlobalKey(),
            title: 'Review your saved results',
            description:
                'Open Previous Tests to browse saved readings, filter by date, '
                'and review recommendations. Your saved records stay on this '
                'device for later reference.',
            icon: Icons.history_rounded,
            tip: 'You can replay this tour anytime from Tutorial.',
          ),
        ],
        onFinish: () => finished = true,
        onSkip: () {},
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Get started').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Get started'));
    await tester.pump();
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Next reveals the top of a new step after scrolling its card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const description =
        'Open Previous Tests to browse saved readings, filter by date, and '
        'review recommendations. Your saved records stay on this device for '
        'later reference. Each record includes the readings collected during '
        'your soil test so you can review your work after returning from the '
        'field. Use the date filter to find a specific visit and open a record '
        'to see its soil readings and mangrove recommendation.';

    await tester.pumpWidget(
      _overlayApp(
        textScaler: TextScaler.linear(2),
        steps: [
          GuidedTourStep(
            targetKey: GlobalKey(),
            title: 'First feature',
            description: description,
            icon: Icons.help_outline,
          ),
          GuidedTourStep(
            targetKey: GlobalKey(),
            title: 'Second feature',
            description: description,
            icon: Icons.history_rounded,
          ),
        ],
        onFinish: () {},
        onSkip: () {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Step 1 of 2').hitTestable(), findsOneWidget);
    expect(find.text('First feature').hitTestable(), findsOneWidget);
    final explanation = find.descendant(
      of: find.byType(GuidedTourOverlay),
      matching: find.byType(SingleChildScrollView),
    );
    await tester.drag(explanation, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('First feature').hitTestable(), findsNothing);
    expect(find.text('Step 1 of 2').hitTestable(), findsOneWidget);
    expect(find.text('Skip tour').hitTestable(), findsOneWidget);
    expect(find.text('Next').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 2').hitTestable(), findsOneWidget);
    expect(find.text('Second feature').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final useEscape in [true, false]) {
    testWidgets(
      '${useEscape ? 'Escape' : 'System Back'} skips instead of completing the tour',
      (tester) async {
        var skipped = 0;
        var finished = 0;
        await tester.pumpWidget(
          _overlayApp(
            steps: [
              GuidedTourStep(
                targetKey: GlobalKey(),
                title: 'A guided introduction',
                description: 'You can leave the tour and explore the app.',
                icon: Icons.help_outline,
              ),
            ],
            onFinish: () => finished++,
            onSkip: () => skipped++,
          ),
        );
        await tester.pumpAndSettle();

        if (useEscape) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pump();

        expect(skipped, 1);
        expect(finished, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Widget _overlayApp({
  required List<GuidedTourStep> steps,
  required VoidCallback onFinish,
  required VoidCallback onSkip,
  Widget background = const SizedBox.expand(),
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return MaterialApp(
    theme: app.buildAppTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: textScaler),
      child: child!,
    ),
    home: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          background,
          Positioned.fill(
            child: GuidedTourOverlay(
              steps: steps,
              onFinish: onFinish,
              onSkip: onSkip,
            ),
          ),
        ],
      ),
    ),
  );
}

class _DisabledLocationGeolocator extends GeolocatorPlatform {
  int serviceChecks = 0;

  @override
  Future<bool> isLocationServiceEnabled() async {
    serviceChecks++;
    return false;
  }
}
