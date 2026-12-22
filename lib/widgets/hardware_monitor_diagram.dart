import 'package:flutter/material.dart';

import '../models/hardware_monitor.dart';
import 'hardware_status_badge.dart';

/// Each probe has its own UART and MAX485. Labels use the available width.
class HardwareMonitorDiagram extends StatelessWidget {
  const HardwareMonitorDiagram({
    super.key,
    required this.snapshot,
    required this.onSelected,
    this.selectedPart,
  });
  final HardwareMonitorSnapshot snapshot;
  final ValueChanged<HardwarePart> onSelected;
  final HardwarePart? selectedPart;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final column = (width - 24) / 2;
      const breadboardSpace = 164.0;
      final extra = MediaQuery.textScalerOf(context).scale(12) > 14
          ? 24.0
          : 0.0;
      final breadboard = Rect.fromLTWH(0, 124 + extra, width, 132);
      final positions = <HardwarePart, Rect>{
        HardwarePart.esp32: Rect.fromLTWH(0, 0, width, 100 + extra),
        HardwarePart.max485Soil: Rect.fromLTWH(
          0,
          174 + breadboardSpace + extra,
          column,
          126 + extra,
        ),
        HardwarePart.max485Npk: Rect.fromLTWH(
          column + 24,
          174 + breadboardSpace + extra,
          column,
          126 + extra,
        ),
        HardwarePart.soilSensor: Rect.fromLTWH(
          0,
          358 + breadboardSpace + 2 * extra,
          column,
          146 + extra,
        ),
        HardwarePart.npkSensor: Rect.fromLTWH(
          column + 24,
          358 + breadboardSpace + 2 * extra,
          column,
          146 + extra,
        ),
        HardwarePart.battery: Rect.fromLTWH(
          0,
          562 + breadboardSpace + 3 * extra,
          width,
          98 + extra,
        ),
      };
      return MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.1,
        child: SizedBox(
          height: 660 + breadboardSpace + 4 * extra,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ConnectionPainter(
                    positions,
                    Theme.of(context).colorScheme,
                    breadboard,
                  ),
                ),
              ),
              Positioned.fromRect(rect: breadboard, child: const _Breadboard()),
              for (final part in HardwarePart.values)
                Positioned.fromRect(
                  rect: positions[part]!,
                  child: _Node(
                    part: part,
                    status: snapshot.component(part),
                    selected: part == selectedPart,
                    onTap: () => onSelected(part),
                  ),
                ),
              Positioned(
                left: 0,
                top: 139 + breadboardSpace + extra,
                width: column,
                child: const _Caption('G16 · G17 · G4', 'Soil channel'),
              ),
              Positioned(
                right: 0,
                top: 139 + breadboardSpace + extra,
                width: column,
                child: const _Caption('G26 · G27 · G25', 'NPK channel'),
              ),
              Positioned(
                left: 0,
                top: 320 + breadboardSpace + 2 * extra,
                width: column,
                child: const _Caption('A / B', 'Yellow / Blue'),
              ),
              Positioned(
                right: 0,
                top: 320 + breadboardSpace + 2 * extra,
                width: column,
                child: const _Caption('A / B', 'Yellow / Blue'),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 523 + breadboardSpace + 3 * extra,
                child: const _Caption(
                  'Battery + / common GND',
                  'Brown / Black probe wires',
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The breadboard is passive; firmware reports health for the six devices.
class _Breadboard extends StatelessWidget {
  const _Breadboard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      image: true,
      label: 'Breadboard with connection holes and power rails',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outline.withValues(alpha: 0.3)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Breadboard',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Expanded(child: CustomPaint(painter: _BreadboardPainter(scheme))),
            ],
          ),
        ),
      ),
    );
  }
}

class _BreadboardPainter extends CustomPainter {
  const _BreadboardPainter(this.scheme);
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(1, size.height / 100);
    final dark = scheme.brightness == Brightness.dark;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, size.width - 1, 99),
      const Radius.circular(5),
    );
    canvas.drawRRect(
      body,
      Paint()..color = dark ? const Color(0xFF28362F) : const Color(0xFFF1F0E9),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..color = scheme.outline.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(10, 48, size.width - 20, 4),
        const Radius.circular(2),
      ),
      Paint()..color = dark ? const Color(0xFF17251E) : const Color(0xFFD4D9D1),
    );
    for (final rail in const [
      (10.0, Color(0xFFC35B50), true),
      (19.0, Color(0xFF548DAA), false),
      (81.0, Color(0xFFC35B50), true),
      (90.0, Color(0xFF548DAA), false),
    ]) {
      final paint = Paint()
        ..color = rail.$2
        ..strokeWidth = 1.2;
      canvas.drawLine(
        Offset(14, rail.$1),
        Offset(size.width - 9, rail.$1),
        paint,
      );
      canvas.drawLine(Offset(4, rail.$1), Offset(9, rail.$1), paint);
      if (rail.$3) {
        canvas.drawLine(
          Offset(6.5, rail.$1 - 2.5),
          Offset(6.5, rail.$1 + 2.5),
          paint,
        );
      }
    }
    final holes = Paint()
      ..color = dark ? const Color(0xFF101C16) : const Color(0xFF9DA69F);
    final columns = ((size.width - 32) / 8).floor().clamp(12, 40);
    final spacing = (size.width - 32) / (columns - 1);
    for (var column = 0; column < columns; column++) {
      final x = 16 + column * spacing;
      for (final y in const [6.0, 23.0, 77.0, 94.0]) {
        canvas.drawCircle(Offset(x, y), 1.1, holes);
      }
      for (var row = 0; row < 5; row++) {
        canvas.drawCircle(Offset(x, 30 + row * 4), 1.2, holes);
        canvas.drawCircle(Offset(x, 54 + row * 4), 1.2, holes);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BreadboardPainter oldDelegate) =>
      oldDelegate.scheme != scheme;
}

class _Caption extends StatelessWidget {
  const _Caption(this.label, this.subtitle);
  final String label;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Center(
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 9,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Node extends StatelessWidget {
  const _Node({
    required this.part,
    required this.status,
    required this.selected,
    required this.onTap,
  });
  final HardwarePart part;
  final HardwareComponentStatus status;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = hardwareHealthColor(context, status.health);
    final wide = part == HardwarePart.esp32 || part == HardwarePart.battery;
    final probe =
        part == HardwarePart.soilSensor || part == HardwarePart.npkSensor;
    final subtitle = switch (part) {
      HardwarePart.esp32 => '38-pin Bluetooth controller',
      HardwarePart.battery =>
        status.voltage == null
            ? '11.1V nominal · 12.6V max'
            : '${status.voltage!.toStringAsFixed(2)}V measured',
      HardwarePart.max485Soil => 'Soil · 5V supply',
      HardwarePart.max485Npk => 'NPK · 5V supply',
      HardwarePart.soilSensor => '5-pin probe',
      HardwarePart.npkSensor => '3-pin probe',
    };
    final labels = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          part == HardwarePart.soilSensor ? 'Soil 7-in-1' : part.title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 2,
          style: TextStyle(
            fontSize: 10,
            height: 1.4,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 7),
        HardwareStatusBadge(health: status.health, compact: true),
      ],
    );
    final illustration = CustomPaint(painter: _Illustration(part, color));
    return Semantics(
      button: true,
      selected: selected,
      label: '${part.title}, ${part.subtitle}: ${status.health.label}',
      hint: 'Open wiring and troubleshooting',
      child: Material(
        color: selected ? color.withValues(alpha: 0.06) : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? color : color.withValues(alpha: 0.3),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('diagram-${part.id}'),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(wide ? 13 : 9),
            child: wide
                ? Row(
                    children: [
                      SizedBox(width: 44, height: 64, child: illustration),
                      const SizedBox(width: 12),
                      Expanded(child: labels),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: scheme.outline,
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 50,
                        height: probe ? 43 : 25,
                        child: illustration,
                      ),
                      const SizedBox(height: 7),
                      labels,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _ConnectionPainter extends CustomPainter {
  const _ConnectionPainter(this.positions, this.scheme, this.breadboard);
  final Map<HardwarePart, Rect> positions;
  final ColorScheme scheme;
  final Rect breadboard;
  @override
  void paint(Canvas canvas, Size size) {
    void wire(List<Offset> points, Color color) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round,
      );
    }

    final muted = scheme.outline.withValues(alpha: 0.5);
    final board = positions[HardwarePart.esp32]!;
    final one = positions[HardwarePart.max485Soil]!;
    final two = positions[HardwarePart.max485Npk]!;
    for (final offset in const [-5.0, 5.0]) {
      wire([
        board.bottomCenter.translate(offset, 0),
        breadboard.topCenter.translate(offset, 0),
      ], muted);
    }
    final junction = breadboard.bottom + 20;
    wire([
      breadboard.bottomCenter.translate(-5, 0),
      Offset(breadboard.center.dx - 5, junction),
      Offset(one.center.dx, junction),
      one.topCenter,
    ], muted);
    wire([
      breadboard.bottomCenter.translate(5, 0),
      Offset(breadboard.center.dx + 5, junction + 6),
      Offset(two.center.dx, junction + 6),
      two.topCenter,
    ], muted);
    for (final pair in [
      (HardwarePart.max485Soil, HardwarePart.soilSensor),
      (HardwarePart.max485Npk, HardwarePart.npkSensor),
    ]) {
      final module = positions[pair.$1]!;
      final sensor = positions[pair.$2]!;
      wire([
        module.bottomCenter.translate(-4, 0),
        sensor.topCenter.translate(-4, 0),
      ], const Color(0xFFBEA351));
      wire([
        module.bottomCenter.translate(4, 0),
        sensor.topCenter.translate(4, 0),
      ], const Color(0xFF648DA8));
    }
    final battery = positions[HardwarePart.battery]!;
    for (final part in [HardwarePart.soilSensor, HardwarePart.npkSensor]) {
      final sensor = positions[part]!;
      wire([
        battery.topCenter.translate(-4, 0),
        Offset(battery.center.dx - 4, sensor.bottom + 9),
        Offset(sensor.center.dx - 4, sensor.bottom + 9),
        sensor.bottomCenter.translate(-4, 0),
      ], const Color(0xFFAA7560));
      wire([
        battery.topCenter.translate(4, 0),
        Offset(battery.center.dx + 4, sensor.bottom + 13),
        Offset(sensor.center.dx + 4, sensor.bottom + 13),
        sensor.bottomCenter.translate(4, 0),
      ], muted);
    }
  }

  @override
  bool shouldRepaint(covariant _ConnectionPainter oldDelegate) =>
      oldDelegate.scheme != scheme ||
      oldDelegate.positions != positions ||
      oldDelegate.breadboard != breadboard;
}

class _Illustration extends CustomPainter {
  const _Illustration(this.part, this.color);
  final HardwarePart part;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 50, size.height / 64);
    final metal = Paint()..color = const Color(0xFFBAC8C0);
    final pcb = Paint()..color = const Color(0xFF355E4C);
    void body(Rect rect) {
      final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(4));
      canvas.drawRRect(rounded, pcb);
      canvas.drawRRect(
        rounded,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    if (part == HardwarePart.esp32) {
      for (var i = 0; i < 19; i++) {
        for (final x in [2.0, 44.0]) {
          canvas.drawRect(Rect.fromLTWH(x, 4 + i * 2.9, 4, 1.7), metal);
        }
      }
      body(const Rect.fromLTWH(7, 0, 36, 64));
      canvas.drawRect(const Rect.fromLTWH(12, 17, 26, 25), metal);
      final antenna = Path()
        ..moveTo(12, 13)
        ..lineTo(12, 5)
        ..lineTo(18, 5)
        ..lineTo(18, 11)
        ..lineTo(24, 11)
        ..lineTo(24, 5)
        ..lineTo(30, 5)
        ..lineTo(30, 11)
        ..lineTo(38, 11);
      canvas.drawPath(
        antenna,
        Paint()
          ..color = const Color(0xFFCEBA83)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      canvas.drawRect(const Rect.fromLTWH(19, 57, 12, 7), metal);
    } else if (part == HardwarePart.max485Soil ||
        part == HardwarePart.max485Npk) {
      body(const Rect.fromLTWH(1, 2, 48, 60));
      canvas.drawRect(
        const Rect.fromLTWH(15, 18, 20, 25),
        Paint()..color = const Color(0xFF1E342A),
      );
      for (var i = 0; i < 4; i++) {
        canvas.drawCircle(Offset(6, 12.0 + 12 * i), 2, metal);
      }
      canvas.drawRect(
        const Rect.fromLTWH(17, 51, 25, 11),
        Paint()..color = const Color(0xFF91B8A7),
      );
    } else if (part == HardwarePart.battery) {
      canvas.drawRect(const Rect.fromLTWH(8, 10, 9, 6), metal);
      canvas.drawRect(
        const Rect.fromLTWH(33, 10, 9, 6),
        Paint()..color = const Color(0xFFB65A4F),
      );
      body(const Rect.fromLTWH(3, 16, 44, 39));
      canvas.drawRect(const Rect.fromLTWH(12, 24, 26, 22), metal);
      canvas.drawLine(
        const Offset(30, 28),
        const Offset(30, 37),
        pcb..strokeWidth = 2,
      );
      canvas.drawLine(const Offset(25, 33), const Offset(35, 33), pcb);
    } else {
      final count = part == HardwarePart.npkSensor ? 3 : 5;
      for (var i = 0; i < count; i++) {
        final x = 7 + 36 / (count - 1) * i;
        final prong = Path()
          ..moveTo(x - 2, 20)
          ..lineTo(x + 2, 20)
          ..lineTo(x + 2, 57)
          ..lineTo(x, 63)
          ..lineTo(x - 2, 57)
          ..close();
        canvas.drawPath(prong, metal);
      }
      body(const Rect.fromLTWH(0, 0, 50, 24));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Illustration oldDelegate) =>
      oldDelegate.part != part || oldDelegate.color != color;
}
