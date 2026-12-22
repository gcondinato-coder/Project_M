import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/widgets/guided_tour_overlay.dart';

void main() {
  testWidgets(
    'the real map receives coordinates and dragging only in its bounds',
    (tester) async {
      _phone(tester, const Size(390, 844));
      final semantics = tester.ensureSemantics();
      try {
        final mapKey = GlobalKey();
        final taps = <Offset>[];
        var dragDistance = Offset.zero;
        var backgroundTaps = 0;
        var proxyActions = 0;
        var finished = 0;
        const mapRect = Rect.fromLTWH(30, 50, 330, 300);

        await tester.pumpWidget(
          _scene(
            targetRect: mapRect,
            target: Semantics(
              label: 'Interactive practice map',
              child: GestureDetector(
                key: mapKey,
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => taps.add(details.localPosition),
                onPanUpdate: (details) => dragDistance += details.delta,
                child: const ColoredBox(color: Colors.green),
              ),
            ),
            step: GuidedTourStep(
              targetKey: mapKey,
              title: 'Pin a practice location',
              description:
                  'This is for testing only. Tap the map to pin a location.',
              icon: Icons.map_outlined,
              allowTargetInteraction: true,
              // Native gestures must take precedence over an optional proxy.
              onTargetTap: () => proxyActions++,
              actionLabel: 'Tap a location near you.',
            ),
            onBackgroundTap: () => backgroundTaps++,
            onFinish: () => finished++,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.bySemanticsLabel('Interactive practice map'),
          findsOneWidget,
        );
        expect(find.text('Next'), findsNothing);
        expect(find.text('Get started'), findsNothing);
        expect(find.text('Continue this step'), findsNothing);
        expect(
          find.byKey(const ValueKey('guided-tour-target-action')),
          findsNothing,
        );

        const firstTap = Offset(67, 82);
        const secondTap = Offset(260, 214);
        await tester.tapAt(mapRect.topLeft + firstTap);
        await tester.tapAt(mapRect.topLeft + secondTap);
        // The spotlight's decorative padding remains blocked.
        await tester.tapAt(Offset(mapRect.right + 3, mapRect.center.dy));
        await tester.tapAt(const Offset(10, 25));
        await tester.pump();
        expect(taps, [firstTap, secondTap]);
        expect(backgroundTaps, 0);
        expect(proxyActions, 0);

        await tester.dragFrom(
          mapRect.topLeft + const Offset(150, 120),
          const Offset(60, 30),
        );
        await tester.pumpAndSettle();
        expect(dragDistance.dx, greaterThan(0));
        expect(dragDistance.dy, greaterThan(0));
        expect(taps, hasLength(2));
        expect(finished, 0);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'a disabled real action stays blocked until the parent enables it',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final targetKey = GlobalKey();
        var actions = 0;
        var finished = 0;

        Widget scene(bool enabled) => _scene(
          targetRect: const Rect.fromLTWH(32, 40, 170, 56),
          target: ElevatedButton(
            key: targetKey,
            onPressed: () => actions++,
            child: const Text('Start test'),
          ),
          step: GuidedTourStep(
            targetKey: targetKey,
            title: 'Start your practice test',
            description: 'You must be within 15 meters of the pin to start.',
            icon: Icons.science_outlined,
            allowTargetInteraction: true,
            actionEnabled: enabled,
            actionLabel: enabled
                ? 'Tap Start test.'
                : 'Move within 15 meters before starting.',
          ),
          onFinish: () => finished++,
        );

        await tester.pumpWidget(scene(false));
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
        await tester.pump();
        expect(actions, 0);
        expect(find.text('Next'), findsNothing);
        expect(find.text('Get started'), findsNothing);
        expect(
          find.text('Move within 15 meters before starting.'),
          findsOneWidget,
        );

        await tester.pumpWidget(scene(true));
        await tester.pumpAndSettle();
        final buttonSemantics = tester.getSemantics(find.byKey(targetKey));
        expect(
          buttonSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
        await tester.pump();
        expect(actions, 1);
        expect(finished, 0);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('a disabled proxy cannot bypass its action gate', (tester) async {
    final targetKey = GlobalKey();
    var actions = 0;
    await tester.pumpWidget(
      _scene(
        targetRect: const Rect.fromLTWH(32, 40, 170, 56),
        target: ElevatedButton(
          key: targetKey,
          onPressed: () {},
          child: const Text('Unavailable feature'),
        ),
        step: GuidedTourStep(
          targetKey: targetKey,
          title: 'Wait for the feature',
          description: 'The feature is not ready yet.',
          icon: Icons.hourglass_empty,
          actionEnabled: false,
          onTargetTap: () => actions++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byKey(targetKey)));
    await tester.pump();
    expect(actions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing real target cannot be completed with a fallback', (
    tester,
  ) async {
    var skipped = 0;
    var finished = 0;
    await tester.pumpWidget(
      _scene(
        step: GuidedTourStep(
          targetKey: GlobalKey(),
          title: 'Save your practice location',
          description: 'Use the real save button after pinning the location.',
          icon: Icons.save_outlined,
          allowTargetInteraction: true,
          actionLabel: 'Tap Save location.',
        ),
        onFinish: () => finished++,
        onSkip: () => skipped++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Continue this step'), findsNothing);
    expect(find.text('Next'), findsNothing);
    expect(find.text('Get started'), findsNothing);
    expect(
      find.text(
        'The highlighted control is not ready yet. '
        'Wait for it to appear, or skip the tour.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Skip tour'));
    await tester.pump();
    expect(skipped, 1);
    expect(finished, 0);
  });

  testWidgets(
    'a short phone with large text preserves the map and scrolls the card',
    (tester) async {
      _phone(tester, const Size(320, 568));
      final mapKey = GlobalKey();
      var taps = 0;
      const mapRect = Rect.fromLTWH(12, 115, 296, 300);
      await tester.pumpWidget(
        _scene(
          textScale: 2,
          targetRect: mapRect,
          target: GestureDetector(
            key: mapKey,
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const ColoredBox(color: Colors.green),
          ),
          step: GuidedTourStep(
            targetKey: mapKey,
            title: 'Pin a nearby location',
            description:
                'This is for testing only. Tap the map to pin a location near '
                'you. You must be within 15 meters of the pin to start a soil '
                'test. Pan the map to choose the practice sampling location, '
                'then save the location to continue the tutorial.',
            icon: Icons.map_outlined,
            allowTargetInteraction: true,
            actionLabel: 'Tap a location near you.',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find
          .ancestor(
            of: find.text('Pin a nearby location'),
            matching: find.byType(Material),
          )
          .first;
      expect(tester.getRect(card).overlaps(mapRect), isFalse);
      expect(find.text('Continue this step'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tapAt(mapRect.center);
      await tester.pump();
      expect(taps, 1);
      final cardScroll = find
          .descendant(
            of: find.byType(GuidedTourOverlay),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      final beforeScroll = tester.getTopLeft(
        find.text('Pin a nearby location'),
      );
      await tester.drag(cardScroll, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Pin a nearby location')).dy,
        lessThan(beforeScroll.dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the native action remains reachable after dragging its parent', (
    tester,
  ) async {
    _phone(tester, const Size(390, 844));
    final targetKey = GlobalKey();
    final scrollController = ScrollController();
    var actions = 0;
    var backgroundTaps = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                SingleChildScrollView(
                  controller: scrollController,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => backgroundTaps++,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 1000),
                        SizedBox(
                          key: targetKey,
                          height: 56,
                          child: ElevatedButton(
                            onPressed: () => actions++,
                            child: const Text('Save pin'),
                          ),
                        ),
                        const SizedBox(height: 1000),
                      ],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: GuidedTourOverlay(
                    steps: [
                      GuidedTourStep(
                        targetKey: targetKey,
                        title: 'Save the practice pin',
                        description: 'Tap Save pin to continue.',
                        icon: Icons.save_outlined,
                        allowTargetInteraction: true,
                        actionLabel: 'Tap Save pin.',
                      ),
                    ],
                    onFinish: () {},
                    onSkip: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final originalCenter = tester.getCenter(find.byKey(targetKey));
      final originalOffset = scrollController.offset;
      await tester.dragFrom(originalCenter, const Offset(0, -120));
      await tester.pumpAndSettle();

      final movedCenter = tester.getCenter(find.byKey(targetKey));
      expect(scrollController.offset, greaterThan(originalOffset + 60));
      expect(movedCenter.dy, lessThan(originalCenter.dy - 60));
      expect(actions, 0);
      // The old hole must stop exposing background content, while the moved
      // native control must receive a real tap without any parent rebuild.
      await tester.tapAt(originalCenter);
      await tester.pump();
      expect(backgroundTaps, 0);
      await tester.tapAt(movedCenter);
      await tester.pump();
      expect(actions, 1);
      expect(backgroundTaps, 0);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    }
  });

  testWidgets('an offscreen native action is revealed after dragging stops', (
    tester,
  ) async {
    _phone(tester, const Size(390, 844));
    final targetKey = GlobalKey();
    final scrollController = ScrollController();
    var actions = 0;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            fit: StackFit.expand,
            children: [
              Scaffold(
                appBar: AppBar(title: const Text('Sampling Navigation')),
                body: SingleChildScrollView(
                  controller: scrollController,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 1000),
                      SizedBox(
                        key: targetKey,
                        height: 56,
                        child: ElevatedButton(
                          onPressed: () => actions++,
                          child: const Text('Start soil test'),
                        ),
                      ),
                      const SizedBox(height: 1000),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                child: GuidedTourOverlay(
                  steps: [
                    GuidedTourStep(
                      targetKey: targetKey,
                      title: 'Start your practice test',
                      description: 'Tap Start soil test to continue.',
                      icon: Icons.science_outlined,
                      allowTargetInteraction: true,
                      actionLabel: 'Tap Start soil test.',
                    ),
                  ],
                  onFinish: () {},
                  onSkip: () {},
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(targetKey);
      final start = tester.getCenter(target);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveTo(Offset(start.dx, 4));
      await tester.pump();
      // The target is fully clipped above the scroll viewport, even though
      // its coordinates still overlap the app bar and overlay surface.
      expect(
        tester.getBottomRight(target).dy,
        lessThan(
          tester.getTopLeft(find.byType(SingleChildScrollView).first).dy,
        ),
      );
      expect(actions, 0);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(target.hitTestable(), findsOneWidget);
      await tester.tapAt(tester.getCenter(target));
      await tester.pump();
      expect(actions, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      scrollController.dispose();
    }
  });

  testWidgets('keyboard traversal can reach an enabled native action', (
    tester,
  ) async {
    final targetKey = GlobalKey();
    var actions = 0;
    await tester.pumpWidget(
      _scene(
        targetRect: const Rect.fromLTWH(32, 40, 170, 56),
        target: ElevatedButton(
          key: targetKey,
          onPressed: () => actions++,
          child: const Text('Save location'),
        ),
        step: GuidedTourStep(
          targetKey: targetKey,
          title: 'Save the pinned location',
          description: 'Use Save location to continue.',
          icon: Icons.save_outlined,
          allowTargetInteraction: true,
          actionLabel: 'Tap Save location.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The card's Skip button is first. Traversal then returns to the screen's
    // native button rather than cycling inside the tooltip forever.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(actions, 1);
    expect(tester.takeException(), isNull);
  });
}

void _phone(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _scene({
  required GuidedTourStep step,
  Widget? target,
  Rect targetRect = Rect.zero,
  VoidCallback? onBackgroundTap,
  VoidCallback? onFinish,
  VoidCallback? onSkip,
  double textScale = 1,
}) => MaterialApp(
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
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onBackgroundTap,
          child: const ColoredBox(color: Colors.white),
        ),
        if (target != null)
          Positioned.fromRect(rect: targetRect, child: target),
        Positioned.fill(
          child: GuidedTourOverlay(
            steps: [step],
            onFinish: onFinish ?? () {},
            onSkip: onSkip ?? () {},
          ),
        ),
      ],
    ),
  ),
);
