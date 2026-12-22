import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/services/app_notifications.dart';

const _notification = ValueKey('app-top-notification');

void main() {
  testWidgets(
    'notifications sit below the status bar with a translucent background',
    (tester) async {
      final context = await _mountApp(tester, topPadding: 24);
      AppNotifications.show(context, message: 'Sampling pin saved');
      await tester.pump();

      final banner = find.byKey(_notification);
      expect(banner, findsOneWidget);
      expect(tester.getTopLeft(banner).dy, closeTo(36, 0.1));
      expect(tester.getTopLeft(banner).dx, closeTo(16, 0.1));
      expect(
        tester.getBottomRight(banner).dx,
        closeTo(
          tester.view.physicalSize.width / tester.view.devicePixelRatio - 16,
          0.1,
        ),
      );
      final decorations = find.descendant(
        of: banner,
        matching: find.byType(DecoratedBox),
      );
      final colors = decorations.evaluate().map((element) {
        final decoration = (element.widget as DecoratedBox).decoration;
        return decoration is BoxDecoration ? decoration.color : null;
      }).whereType<Color>();
      expect(
        colors.any((color) => (color.a - 0.90).abs() < 0.01),
        isTrue,
        reason:
            'The message background should remain readable and translucent.',
      );
      await _disposeApp(tester);
    },
  );

  testWidgets('different notifications appear in order without overlapping', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    AppNotifications.show(context, message: 'Pin saved');
    AppNotifications.show(context, message: 'Inside the sampling area');
    await tester.pump();
    expect(find.byKey(_notification), findsOneWidget);
    expect(find.text('Pin saved'), findsOneWidget);
    expect(find.text('Inside the sampling area'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pin saved'), findsOneWidget);
    expect(find.text('Inside the sampling area'), findsNothing);
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pump();
    expect(find.byKey(_notification), findsOneWidget);
    expect(find.text('Pin saved'), findsNothing);
    expect(find.text('Inside the sampling area'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.byKey(_notification), findsNothing);
    await _disposeApp(tester);
  });

  testWidgets('repeated messages from one owner do not flood the queue', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    final owner = Object();
    AppNotifications.show(context, message: 'Pin saved', owner: owner);
    AppNotifications.show(context, message: 'Pin saved', owner: owner);
    AppNotifications.show(context, message: 'Arrived', owner: owner);
    AppNotifications.show(context, message: 'Arrived', owner: owner);
    await tester.pump();
    expect(find.text('Pin saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.text('Arrived'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.byKey(_notification), findsNothing);
    await _disposeApp(tester);
  });

  testWidgets('clear removes both the current and waiting notification', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    AppNotifications.show(context, message: 'Current notice');
    AppNotifications.show(context, message: 'Waiting notice');
    await tester.pump();
    AppNotifications.clear(context);
    await tester.pump();
    expect(find.byKey(_notification), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Waiting notice'), findsNothing);
    await _disposeApp(tester);
  });

  testWidgets('dismissOwner removes that owner without losing other notices', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    final navigationOwner = Object();
    final soilOwner = Object();
    AppNotifications.show(
      context,
      message: 'Navigation notice',
      owner: navigationOwner,
    );
    AppNotifications.show(
      context,
      message: 'Navigation queued notice',
      owner: navigationOwner,
    );
    AppNotifications.show(context, message: 'Soil notice', owner: soilOwner);
    await tester.pump();
    AppNotifications.dismissOwner(context, navigationOwner);
    await tester.pump();
    expect(find.text('Navigation notice'), findsNothing);
    expect(find.text('Navigation queued notice'), findsNothing);
    expect(find.text('Soil notice'), findsOneWidget);
    expect(find.byKey(_notification), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('waiting notices recheck their condition before appearing', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    var insideSamplingArea = true;
    AppNotifications.show(context, message: 'Pin saved');
    AppNotifications.show(
      context,
      message: 'Inside sampling area',
      shouldShow: () => insideSamplingArea,
    );
    AppNotifications.show(context, message: 'Next valid notice');
    await tester.pump();
    insideSamplingArea = false;
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.text('Inside sampling area'), findsNothing);
    expect(find.text('Next valid notice'), findsOneWidget);
    expect(find.byKey(_notification), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('notification actions work once and release the next message', (
    tester,
  ) async {
    final context = await _mountApp(tester);
    var actionCalls = 0;
    AppNotifications.show(
      context,
      message: 'GPS needs refreshing',
      actionLabel: 'Refresh GPS',
      onAction: () => actionCalls++,
    );
    AppNotifications.show(context, message: 'Next notice');
    await tester.pump();
    await tester.tap(find.text('Refresh GPS'));
    await tester.pump();
    expect(actionCalls, 1);
    expect(find.text('GPS needs refreshing'), findsNothing);
    expect(find.text('Next notice'), findsOneWidget);
    expect(find.byKey(_notification), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('queued actions from a disposed screen are skipped', (
    tester,
  ) async {
    late BuildContext stableContext;
    late BuildContext originContext;
    late StateSetter update;
    var showOrigin = true;
    var staleActionCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            stableContext = context;
            update = setState;
            return Scaffold(
              body: showOrigin
                  ? Builder(
                      builder: (context) {
                        originContext = context;
                        return const Text('Origin screen');
                      },
                    )
                  : const SizedBox.shrink(),
            );
          },
        ),
      ),
    );
    AppNotifications.show(stableContext, message: 'Current notice');
    AppNotifications.show(
      originContext,
      message: 'Stale GPS action',
      actionLabel: 'Retry stale request',
      onAction: () => staleActionCalls++,
    );
    AppNotifications.show(stableContext, message: 'Still relevant');
    await tester.pump();
    update(() => showOrigin = false);
    await tester.pump();
    expect(originContext.mounted, isFalse);
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.text('Stale GPS action'), findsNothing);
    expect(find.text('Still relevant'), findsOneWidget);
    expect(staleActionCalls, 0);
    await _disposeApp(tester);
  });

  testWidgets('top notifications keep unrelated controls usable', (
    tester,
  ) async {
    var tapCount = 0;
    final context = await _mountApp(tester, onUnderlyingTap: () => tapCount++);
    AppNotifications.show(context, message: 'Pin saved');
    await tester.pump();
    await tester.tap(find.text('Underlying control'));
    await tester.pump();
    expect(tapCount, 1);
    expect(find.text('Pin saved'), findsOneWidget);
    await _disposeApp(tester);
  });

  testWidgets('different routes share one notification queue', (tester) async {
    final homeContext = await _mountApp(tester);
    AppNotifications.show(homeContext, message: 'Home notice');
    await tester.pump();
    late BuildContext soilContext;
    Navigator.of(homeContext).push<void>(
      MaterialPageRoute(
        builder: (context) {
          soilContext = context;
          return const Scaffold(body: Center(child: Text('Soil screen')));
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Home notice').hitTestable(), findsOneWidget);
    expect(find.byKey(_notification), findsOneWidget);
    AppNotifications.show(soilContext, message: 'Soil notice');
    await tester.pump();
    expect(find.byKey(_notification), findsOneWidget);
    expect(find.text('Home notice'), findsOneWidget);
    expect(find.text('Soil notice'), findsNothing);
    expect(find.text('Soil screen'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.text('Home notice'), findsNothing);
    expect(find.text('Soil notice'), findsOneWidget);
    expect(find.byKey(_notification), findsOneWidget);
    await _disposeApp(tester);
  });
}

Future<BuildContext> _mountApp(
  WidgetTester tester, {
  double topPadding = 0,
  VoidCallback? onUnderlyingTap,
}) async {
  late BuildContext originContext;
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [AppNotifications.createNavigatorObserver()],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(padding: EdgeInsets.only(top: topPadding)),
        child: child!,
      ),
      home: Builder(
        builder: (context) {
          originContext = context;
          return Scaffold(
            body: Center(
              child: TextButton(
                onPressed: onUnderlyingTap ?? () {},
                child: const Text('Underlying control'),
              ),
            ),
          );
        },
      ),
    ),
  );
  return originContext;
}

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 4));
  expect(tester.takeException(), isNull);
}
