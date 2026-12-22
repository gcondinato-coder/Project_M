import 'package:flutter/material.dart';

import '../models/hardware_monitor.dart';

Color hardwareHealthColor(BuildContext context, HardwareHealth health) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (health) {
    HardwareHealth.working => Color(dark ? 0xFF80D6A3 : 0xFF267A4A),
    HardwareHealth.fault => Color(dark ? 0xFFFFB4AB : 0xFFB42318),
    HardwareHealth.stale => Color(dark ? 0xFFF1C66D : 0xFF93620A),
    HardwareHealth.unknown ||
    HardwareHealth.disconnected => Theme.of(context).colorScheme.outline,
  };
}

class HardwareStatusBadge extends StatelessWidget {
  const HardwareStatusBadge({
    super.key,
    required this.health,
    this.compact = false,
  });
  final HardwareHealth health;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = hardwareHealthColor(context, health);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            switch (health) {
              HardwareHealth.working => Icons.check_circle_rounded,
              HardwareHealth.fault => Icons.error_rounded,
              HardwareHealth.stale => Icons.schedule_rounded,
              HardwareHealth.unknown => Icons.help_outline_rounded,
              HardwareHealth.disconnected => Icons.link_off_rounded,
            },
            color: color,
            size: compact ? 11 : 14,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              compact && health == HardwareHealth.unknown
                  ? 'Unverified'
                  : health.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: compact ? 10 : 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
