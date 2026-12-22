import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/app_theme.dart';
import 'package:projectm/models/hardware_monitor.dart';
import 'package:projectm/monitoring_screen.dart';
import 'package:projectm/services/soil_ble_service.dart';
import 'package:projectm/widgets/hardware_monitor_diagram.dart';

class _MonitorService extends SoilBleService {
  int requests = 0;

  @override
  bool get isConnected => connected.value;

  @override
  Future<void> startAutomaticConnection() async {}

  @override
  Future<void> requestHardwareStatus() async {
    requests++;
  }
}

HardwareMonitorSnapshot _report({HardwareHealth soil = HardwareHealth.fault}) =>
    HardwareMonitorSnapshot(
      connected: true,
      updatedAt: DateTime(2026, 11, 17, 14, 30),
      components: {
        HardwarePart.esp32: const HardwareComponentStatus(
          health: HardwareHealth.working,
          detail: 'Firmware responding',
        ),
        HardwarePart.max485Npk: const HardwareComponentStatus(
          health: HardwareHealth.working,
          detail: 'NPK bus reply received',
        ),
        HardwarePart.npkSensor: const HardwareComponentStatus(
          health: HardwareHealth.working,
          detail: 'NPK response received',
        ),
        HardwarePart.soilSensor: HardwareComponentStatus(
          health: soil,
          detail: soil == HardwareHealth.fault
              ? 'No response; check power and wiring'
              : 'Probe responding',
        ),
      },
    );

void main() {
  testWidgets('monitoring requests status and diagram details stay live', (
    tester,
  ) async {
    final service = _MonitorService();
    service.connected.value = true;
    service.hardware.value = _report();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: MonitoringScreen(service: service),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.requests, 1);
    expect(find.text('ESP32 connected'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('count-Working'))).data,
      '3',
    );
    expect(find.byKey(const ValueKey('diagram-max485_soil')), findsOneWidget);
    expect(find.byKey(const ValueKey('diagram-max485_npk')), findsOneWidget);
    final probe = find.byKey(const ValueKey('diagram-soil_sensor'));
    await tester.ensureVisible(probe);
    await tester.pumpAndSettle();
    await tester.tap(probe);
    await tester.pumpAndSettle();
    expect(find.text('What to check'), findsOneWidget);
    expect(find.text('No response; check power and wiring'), findsWidgets);
    service.hardware.value = _report(soil: HardwareHealth.working);
    await tester.pumpAndSettle();
    expect(find.text('Probe responding'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    // Closing Monitoring keeps the app-wide Bluetooth link alive.
    expect(service.isConnected, isTrue);
    await tester.runAsync(service.dispose);
  });

  testWidgets('disconnect clears colors and disables status request', (
    tester,
  ) async {
    final service = _MonitorService();
    service.connected.value = true;
    service.hardware.value = _report();
    await tester.pumpWidget(
      MaterialApp(home: MonitoringScreen(service: service)),
    );
    await tester.pumpAndSettle();
    service.connected.value = false;
    service.hardware.value = const HardwareMonitorSnapshot.disconnected();
    await tester.pumpAndSettle();
    expect(find.text('Waiting for Bluetooth'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('count-Working'))).data,
      '0',
    );
    final button = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Check now',
      ),
    );
    expect(button.onPressed, isNull);
    final diagram = tester.widget<HardwareMonitorDiagram>(
      find.byType(HardwareMonitorDiagram),
    );
    for (final part in HardwarePart.values) {
      expect(
        diagram.snapshot.component(part).health,
        HardwareHealth.disconnected,
      );
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(service.dispose);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'narrow screen supports large text in ${brightness.name} theme',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = _MonitorService();
        service.hardware.value = const HardwareMonitorSnapshot.disconnected();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: MonitoringScreen(service: service),
          ),
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -700),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(service.dispose);
      },
    );
  }

  testWidgets('component view opens the NPK module with its own GPIO wiring', (
    tester,
  ) async {
    final service = _MonitorService();
    service.connected.value = true;
    service.hardware.value = _report();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: MonitoringScreen(service: service),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Components'));
    await tester.pumpAndSettle();
    final module = find.byKey(const ValueKey('component-max485_npk'));
    await tester.ensureVisible(module);
    await tester.pumpAndSettle();
    await tester.tap(module);
    await tester.pumpAndSettle();
    expect(find.text('GPIO26'), findsOneWidget);
    expect(find.text('GPIO27'), findsOneWidget);
    expect(find.text('GPIO25'), findsOneWidget);
    expect(find.text('GPIO16'), findsNothing);
    expect(service.requests, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(service.dispose);
  });
}
