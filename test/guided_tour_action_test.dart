import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';

void main() {
  testWidgets('an action requires the highlighted target and runs once', (
    tester,
  ) async {
    final targetKey = GlobalKey();
    var actions = 0;
    var backgroundActions = 0;
    var finished = 0;

    await tester.pumpWidget(
      _tourApp(
        targetKey: targetKey,
        onBackgroundTap: () => backgroundActions++,
        steps: [
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Find your sampling point',
            description: 'Open the map to choose a practice sampling point.',
            icon: Icons.navigation_outlined,
            actionLabel: 'Tap Navigate to continue.',
            onTargetTap: () => actions++,
          ),
        ],
        onFinish: () => finished++,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tap Navigate to continue.'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    expect(find.text('Get started'), findsNothing);
    expect(find.text('Continue this step'), findsNothing);
    final targetRect = tester.getRect(find.byKey(targetKey));
    final actionFinder = find.byKey(
      const ValueKey('guided-tour-target-action'),
    );
    expect(tester.getRect(actionFinder), targetRect);
    final semantics = tester.widget<Semantics>(actionFinder);
    expect(semantics.properties.button, isTrue);
    expect(semantics.properties.label, 'Tap Navigate to continue.');

    // The visual spotlight has padding, but only the actual target is active.
    await tester.tapAt(Offset(targetRect.right + 3, targetRect.center.dy));
    await tester.tapAt(const Offset(780, 580));
    await tester.pump();
    expect(actions, 0);

    await tester.tapAt(targetRect.center);
    await tester.pump();
    await tester.tapAt(targetRect.center);
    await tester.pump();

    expect(actions, 1);
    expect(backgroundActions, 0);
    expect(finished, 0);
    expect(find.byType(GuidedTourOverlay), findsOneWidget);
  });

  testWidgets('an unavailable action target has a labeled fallback', (
    tester,
  ) async {
    var actions = 0;
    var finished = 0;

    await tester.pumpWidget(
      _tourApp(
        steps: [
          GuidedTourStep(
            targetKey: GlobalKey(),
            title: 'Open the map',
            description: 'Choose a sampling point close to you.',
            icon: Icons.map_outlined,
            actionLabel: 'Tap Navigate to continue.',
            onTargetTap: () => actions++,
          ),
        ],
        onFinish: () => finished++,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('guided-tour-target-action')),
      findsNothing,
    );
    expect(find.text('Continue this step'), findsOneWidget);
    expect(find.text('Get started'), findsNothing);

    await tester.tap(find.text('Continue this step'));
    await tester.pump();
    await tester.tap(find.text('Continue this step'));
    await tester.pump();

    expect(actions, 1);
    expect(finished, 0);
    expect(find.byType(GuidedTourOverlay), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard users can focus and activate a mandatory target', (
    tester,
  ) async {
    final targetKey = GlobalKey();
    var actions = 0;

    await tester.pumpWidget(
      _tourApp(
        targetKey: targetKey,
        initialStepIndex: 1,
        allowBack: false,
        steps: [
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Introduction complete',
            description: 'The interactive part of the tutorial is ready.',
            icon: Icons.info_outline,
          ),
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Open the map',
            description: 'Use the highlighted Navigate button to continue.',
            icon: Icons.navigation_outlined,
            actionLabel: 'Tap Navigate to continue.',
            onTargetTap: () => actions++,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Back'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(actions, 1);
    expect(find.byType(GuidedTourOverlay), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(actions, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resuming and re-entering a step preserve tour control', (
    tester,
  ) async {
    final targetKey = GlobalKey();
    var actions = 0;
    final changedSteps = <int>[];

    await tester.pumpWidget(
      _tourApp(
        targetKey: targetKey,
        initialStepIndex: 1,
        onStepChanged: changedSteps.add,
        steps: [
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Learn about the map',
            description: 'Your map helps you find a sampling point.',
            icon: Icons.map_outlined,
          ),
          GuidedTourStep(
            targetKey: targetKey,
            title: 'Open the map',
            description: 'Now open the map and try it.',
            icon: Icons.navigation_outlined,
            actionLabel: 'Tap Navigate to continue.',
            onTargetTap: () => actions++,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Open the map'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
    await tester.pump();
    expect(actions, 1);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Learn about the map'), findsOneWidget);
    expect(changedSteps, [0]);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
    await tester.pump();
    expect(actions, 2);
    expect(changedSteps, [0, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mandatory actions remain reachable with large text on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semanticsHandle = tester.ensureSemantics();
    try {
      final targetKey = GlobalKey();
      var actions = 0;
      var finished = 0;
      const description =
          'This is for testing only. Tap the map to pin a location near you. '
          'You must be within 15 meters of that pin before you can start a soil '
          'test. The tutorial will help you prepare the sample, review your '
          'readings, and save the result. After the first test, you will return '
          'home and use Test Soil to practice another result before opening '
          'Previous Tests. You can scroll this explanation to read every step '
          'while keeping the highlighted Navigate control available.';

      List<GuidedTourStep> steps(GlobalKey key) => [
        GuidedTourStep(
          targetKey: key,
          title: 'Introduction complete',
          description: 'Continue with the interactive tutorial.',
          icon: Icons.info_outline,
        ),
        GuidedTourStep(
          targetKey: key,
          title: 'Find your sampling point',
          description: description,
          icon: Icons.navigation_outlined,
          actionLabel: 'Tap Navigate to continue.',
          onTargetTap: () => actions++,
        ),
      ];

      await tester.pumpWidget(
        _tourApp(
          targetKey: targetKey,
          targetAlignment: const Alignment(0, 0.65),
          textScale: 2,
          initialStepIndex: 1,
          allowBack: false,
          steps: steps(targetKey),
          onFinish: () => finished++,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Back'), findsNothing);
      expect(find.text('Next'), findsNothing);
      expect(find.text('Get started'), findsNothing);
      final actionFinder = find.byKey(
        const ValueKey('guided-tour-target-action'),
      );
      final fallbackFinder = find.widgetWithText(
        FilledButton,
        'Continue this step',
      );
      expect(
        actionFinder.evaluate().isNotEmpty ||
            fallbackFinder.evaluate().isNotEmpty,
        isTrue,
      );
      final availableAction = actionFinder.evaluate().isNotEmpty
          ? actionFinder
          : fallbackFinder;
      final actionSemantics = tester
          .getSemantics(availableAction)
          .getSemanticsData();
      expect(actionSemantics.flagsCollection.isButton, isTrue);
      expect(actionSemantics.hasAction(SemanticsAction.tap), isTrue);
      final actionCenter = tester.getCenter(availableAction);
      expect(
        const Rect.fromLTWH(0, 0, 320, 568).contains(actionCenter),
        isTrue,
      );
      await tester.tapAt(actionCenter);
      await tester.pump();
      expect(actions, 1);
      expect(finished, 0);
      expect(tester.takeException(), isNull);

      // A missing target must still offer an accessible, reachable action at the
      // same viewport and text size, without finishing the tutorial by itself.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(
        _tourApp(
          textScale: 2,
          initialStepIndex: 1,
          allowBack: false,
          steps: steps(GlobalKey()),
          onFinish: () => finished++,
        ),
      );
      await tester.pumpAndSettle();
      expect(actionFinder, findsNothing);
      expect(fallbackFinder, findsOneWidget);
      expect(find.text('Back'), findsNothing);
      final fallbackSemantics = tester
          .getSemantics(fallbackFinder)
          .getSemanticsData();
      expect(fallbackSemantics.label, 'Continue this step');
      expect(fallbackSemantics.flagsCollection.isButton, isTrue);
      expect(fallbackSemantics.hasAction(SemanticsAction.tap), isTrue);
      await tester.tap(fallbackFinder);
      await tester.pump();
      expect(actions, 2);
      expect(finished, 0);
      expect(tester.takeException(), isNull);
    } finally {
      semanticsHandle.dispose();
    }
  });
}

Widget _tourApp({
  required List<GuidedTourStep> steps,
  GlobalKey? targetKey,
  VoidCallback? onBackgroundTap,
  VoidCallback? onFinish,
  int initialStepIndex = 0,
  ValueChanged<int>? onStepChanged,
  bool allowBack = true,
  Alignment targetAlignment = Alignment.topLeft,
  double textScale = 1,
}) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (targetKey != null)
            AbsorbPointer(
              child: Align(
                alignment: targetAlignment,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: ElevatedButton(
                    key: targetKey,
                    onPressed: onBackgroundTap ?? () {},
                    child: const Text('Navigate'),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: GuidedTourOverlay(
              steps: steps,
              initialStepIndex: initialStepIndex,
              onStepChanged: onStepChanged,
              allowBack: allowBack,
              onFinish: onFinish ?? () {},
              onSkip: () {},
            ),
          ),
        ],
      ),
    ),
  );
}
