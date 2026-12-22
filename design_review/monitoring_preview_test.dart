// Run explicitly with `flutter test --no-pub design_review/monitoring_preview_test.dart`.
// This screenshot harness uses synthetic diagnostics; the app has no demo health.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/app_theme.dart';
import 'package:projectm/models/hardware_monitor.dart';
import 'package:projectm/monitoring_screen.dart';
import 'package:projectm/services/soil_ble_service.dart';

class _PreviewService extends SoilBleService {
  @override
  bool get isConnected => connected.value;
  @override
  Future<void> startAutomaticConnection() async {}
  @override
  Future<void> requestHardwareStatus() async {}
}

void main() {
  testWidgets('capture hardware monitoring for design review', (tester) async {
    await tester.runAsync(() async {
      for (final family in ['Inter', 'Poppins']) {
        final loader = FontLoader(family)
          ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf'));
        await loader.load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final service = _PreviewService();
    service.connected.value = true;
    service.hardware.value = HardwareMonitorSnapshot.fromJson({
      'type': 'hardware',
      'components': {
        'npk_sensor': {
          'status': 'working',
          'detail': 'Recent valid Modbus response',
        },
        'soil_sensor': {
          'status': 'fault',
          'detail': 'Not responding; check power, wiring and slave address',
        },
        'max485_soil': {
          'status': 'unknown',
          'detail': 'No soil reply; check MAX485 #1, wiring and power',
        },
        'max485_npk': {
          'status': 'working',
          'detail': 'NPK response verifies MAX485 #2 communication',
        },
        'esp32': {
          'status': 'working',
          'detail': 'Firmware and Bluetooth responding',
        },
        'battery': {
          'status': 'unknown',
          'detail': 'Voltage sensing not configured',
        },
      },
    }, receivedAt: DateTime(2026, 11, 17, 14, 30))!;
    for (final brightness in Brightness.values) {
      tester.view.physicalSize = const Size(430, 1450);
      const boundaryKey = ValueKey('preview-boundary');
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(brightness: brightness),
            home: MonitoringScreen(service: service),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          'design_review/monitoring-${brightness.name}.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(service.dispose);
  });
}
