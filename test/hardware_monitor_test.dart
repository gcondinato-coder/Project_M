import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/hardware_monitor.dart';

void main() {
  test(
    'MAX485 statuses remain independent and legacy shared status is unassigned',
    () {
      final report = HardwareMonitorSnapshot.fromJson({
        'type': 'hardware',
        'components': {
          'max485_soil': {'status': 'working'},
          'max485_npk': {'status': 'unknown'},
          'soil_sensor': {'status': 'working'},
          'npk_sensor': {'status': 'fault'},
        },
      }, receivedAt: DateTime(2026, 11, 17))!;
      expect(HardwarePart.values.length, 6);
      expect(
        report.component(HardwarePart.max485Soil).health,
        HardwareHealth.working,
      );
      expect(
        report.component(HardwarePart.max485Npk).health,
        HardwareHealth.unknown,
      );
      final legacy = HardwareMonitorSnapshot.fromJson({
        'type': 'hardware',
        'components': {
          'max485': {'status': 'working'},
          'esp32': {'status': 'working'},
        },
      }, receivedAt: DateTime(2026, 11, 17))!;
      expect(
        legacy.component(HardwarePart.max485Soil).health,
        HardwareHealth.unknown,
      );
      expect(
        legacy.component(HardwarePart.max485Npk).health,
        HardwareHealth.unknown,
      );
    },
  );

  test('invalid voltages never become battery measurements', () {
    for (final voltage in [double.nan, double.infinity, -1, '12.4', null]) {
      final report = HardwareMonitorSnapshot.fromJson({
        'type': 'hardware',
        'components': {
          'battery': {'status': 'unknown', 'voltage': voltage},
        },
      }, receivedAt: DateTime(2026, 11, 17));
      expect(report!.component(HardwarePart.battery).voltage, isNull);
      expect(
        report.component(HardwarePart.battery).health,
        HardwareHealth.unknown,
      );
    }
  });

  test('unknown parts remain unknown when other checks become stale', () {
    final report = HardwareMonitorSnapshot.fromJson({
      'type': 'hardware',
      'components': {
        'npk_sensor': {'status': 'unknown', 'detail': 'Not configured'},
        'soil_sensor': {'status': 'fault', 'detail': 'No response'},
      },
    }, receivedAt: DateTime(2026, 11, 17))!.asStale();
    expect(
      report.component(HardwarePart.npkSensor).health,
      HardwareHealth.unknown,
    );
    expect(
      report.component(HardwarePart.soilSensor).health,
      HardwareHealth.stale,
    );
    expect(report.count(HardwareHealth.working), 0);
  });
}
