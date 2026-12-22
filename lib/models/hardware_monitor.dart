/// Hardware health comes from diagnostic evidence, never from soil values.
enum HardwarePart {
  npkSensor('npk_sensor', 'NPK sensor', '3-pin probe · Channel 2'),
  soilSensor('soil_sensor', 'Soil sensor', '7-in-1 · 5-pin probe · Channel 1'),
  max485Soil('max485_soil', 'MAX485 #1', 'Soil sensor channel'),
  max485Npk('max485_npk', 'MAX485 #2', 'NPK sensor channel'),
  esp32('esp32', 'ESP32-WROOM-32', '38-pin development board'),
  battery('battery', 'Letume battery', '11.1V nominal · Up to 12.6V');

  const HardwarePart(this.id, this.title, this.subtitle);

  final String id;
  final String title;
  final String subtitle;

  String get troubleshooting => switch (this) {
    npkSensor =>
      'Check probe power and its A/B wires to MAX485 #2. Confirm the NPK address, baud rate, and register map. This channel uses GPIO26/27 and GPIO25 direction control.',
    soilSensor =>
      'Check probe power and its A/B wires to MAX485 #1. Confirm the original 7-in-1 settings. This channel uses GPIO16/17 and GPIO4 direction control.',
    max485Soil =>
      'Check MAX485 #1 power and common ground, RO to GPIO16, DI to GPIO17, and DE/RE to GPIO4. A missing soil response can also mean probe power, wiring, or configuration trouble.',
    max485Npk =>
      'Check MAX485 #2 power and common ground, RO to GPIO26, DI to GPIO27, and DE/RE to GPIO25. The soil channel cannot verify this separate module.',
    esp32 =>
      'Check the regulated board supply and keep the board nearby. Confirm ESP32_SoilSensor is paired and the monitoring firmware is installed.',
    battery =>
      'Check the terminals and measure voltage with a meter. Live battery health requires a configured voltage sensor and limits appropriate for your battery.',
  };

  /// Connections supplied by the user; voltage ratings are not measurements.
  List<(String, String)> get wiring => switch (this) {
    npkSensor => const [
      ('Yellow · A', 'MAX485 #2 A'),
      ('Blue · B', 'MAX485 #2 B'),
      ('Brown · V+', 'Battery positive rail'),
      ('Black · GND', 'Common ground'),
    ],
    soilSensor => const [
      ('Yellow · A', 'MAX485 #1 A'),
      ('Blue · B', 'MAX485 #1 B'),
      ('Brown · V+', 'Battery positive rail'),
      ('Black · GND', 'Common ground'),
    ],
    max485Soil => const [
      ('RO → ESP32 RX', 'GPIO16'),
      ('DI ← ESP32 TX', 'GPIO17'),
      ('DE + RE', 'GPIO4'),
      ('VCC', 'ESP32 5V supply'),
      ('GND', 'Common ground'),
      ('A / B', 'Soil probe yellow / blue'),
    ],
    max485Npk => const [
      ('RO → ESP32 RX', 'GPIO26'),
      ('DI ← ESP32 TX', 'GPIO27'),
      ('DE + RE', 'GPIO25'),
      ('VCC', 'ESP32 5V supply'),
      ('GND', 'Common ground'),
      ('A / B', 'NPK probe yellow / blue'),
    ],
    esp32 => const [
      ('Soil RX / TX / DIR', 'GPIO16 / 17 / 4'),
      ('NPK RX / TX / DIR', 'GPIO26 / 27 / 25'),
      ('5V / GND', 'Both MAX485 modules'),
      ('Board supply', 'Regulated supply'),
    ],
    battery => const [
      ('Red · positive', 'Positive rail → both brown probe wires'),
      ('Black · negative', 'Ground rail → shared GND'),
      ('Label rating', '11.1V nominal · Up to 12.6V'),
      ('Voltage sensing', 'Separate calibrated ADC divider required'),
    ],
  };
}

enum HardwareHealth {
  working('Working'),
  fault('Fault detected'),
  unknown('Not verified'),
  stale('Update overdue'),
  disconnected('Disconnected');

  const HardwareHealth(this.label);
  final String label;
}

class HardwareComponentStatus {
  const HardwareComponentStatus({
    required this.health,
    required this.detail,
    this.voltage,
  });

  final HardwareHealth health;
  final String detail;
  final double? voltage;
}

class HardwareMonitorSnapshot {
  const HardwareMonitorSnapshot({
    required this.connected,
    this.updatedAt,
    this.components = const {},
    this.stale = false,
  });

  const HardwareMonitorSnapshot.disconnected()
    : connected = false,
      updatedAt = null,
      components = const {},
      stale = false;

  final bool connected;
  final DateTime? updatedAt;
  final Map<HardwarePart, HardwareComponentStatus> components;
  final bool stale;

  HardwareComponentStatus component(HardwarePart part) {
    if (!connected) {
      return const HardwareComponentStatus(
        health: HardwareHealth.disconnected,
        detail: 'Connect to the ESP32 to check this part.',
      );
    }
    final reported = components[part];
    if (stale &&
        reported != null &&
        reported.health != HardwareHealth.unknown) {
      return const HardwareComponentStatus(
        health: HardwareHealth.stale,
        detail: 'No recent diagnostic report. Check the connection and retry.',
      );
    }
    if (reported != null) return reported;
    if (part == HardwarePart.esp32 && updatedAt == null) {
      return const HardwareComponentStatus(
        health: HardwareHealth.working,
        detail: 'Bluetooth link established. Waiting for firmware diagnostics.',
      );
    }
    return HardwareComponentStatus(
      health: HardwareHealth.unknown,
      detail: part == HardwarePart.battery
          ? 'Battery voltage sensing has not been reported.'
          : 'Waiting for this part\'s diagnostic report.',
    );
  }

  int count(HardwareHealth health) => HardwarePart.values
      .where((part) => component(part).health == health)
      .length;

  HardwareMonitorSnapshot asStale() => HardwareMonitorSnapshot(
    connected: connected,
    updatedAt: updatedAt,
    components: components,
    stale: true,
  );

  /// A report is a complete snapshot. Missing/invalid parts become unknown,
  /// so a partial packet cannot keep an old green indicator alive.
  static HardwareMonitorSnapshot? fromJson(
    Object? json, {
    required DateTime receivedAt,
  }) {
    if (json is! Map || json['type'] != 'hardware') return null;
    final rawComponents = json['components'];
    if (rawComponents is! Map) return null;
    final components = <HardwarePart, HardwareComponentStatus>{};
    for (final part in HardwarePart.values) {
      final raw = rawComponents[part.id];
      if (raw is! Map) continue;
      final health = switch (raw['status']) {
        'working' => HardwareHealth.working,
        'fault' => HardwareHealth.fault,
        'unknown' => HardwareHealth.unknown,
        _ => null,
      };
      if (health == null) continue;
      final detail = raw['detail'];
      final rawVoltage = raw['voltage'];
      final voltage = rawVoltage is num ? rawVoltage.toDouble() : null;
      components[part] = HardwareComponentStatus(
        health: health,
        detail: detail is String && detail.trim().isNotEmpty
            ? detail.trim().substring(0, detail.trim().length.clamp(0, 300))
            : health.label,
        voltage: voltage != null && voltage.isFinite && voltage >= 0
            ? voltage
            : null,
      );
    }
    if (components.isEmpty) return null;
    return HardwareMonitorSnapshot(
      connected: true,
      updatedAt: receivedAt,
      components: Map.unmodifiable(components),
    );
  }
}
