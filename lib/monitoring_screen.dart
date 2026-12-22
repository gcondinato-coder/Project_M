import 'dart:async';

import 'package:flutter/material.dart';

import 'app_theme.dart' as app;
import 'models/hardware_monitor.dart';
import 'services/soil_ble_service.dart';
import 'widgets/hardware_monitor_diagram.dart';
import 'widgets/hardware_status_badge.dart';

class MonitoringScreen extends StatefulWidget {
  const MonitoringScreen({super.key, this.service});
  final SoilBleService? service;
  @override
  State<MonitoringScreen> createState() => _MonitoringScreenState();
}

class _MonitoringScreenState extends State<MonitoringScreen> {
  late final SoilBleService _service;
  HardwarePart? _selectedPart;
  bool _componentsView = false;
  bool _checking = false;
  String? _requestError;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SoilBleService.shared;
    _service.connected.addListener(_handleConnection);
    if (_service.isConnected) {
      unawaited(_checkHardware());
    } else {
      unawaited(_service.startAutomaticConnection());
    }
  }

  void _handleConnection() {
    if (_service.isConnected) unawaited(_checkHardware());
  }

  Future<void> _checkHardware() async {
    if (_checking || !_service.isConnected) return;
    setState(() {
      _checking = true;
      _requestError = null;
    });
    try {
      await _service.requestHardwareStatus();
    } on Object {
      if (mounted) {
        setState(
          () => _requestError =
              'Could not request a check. Try again when connected.',
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _service.connected.removeListener(_handleConnection);
    super.dispose();
  }

  void _inspect(HardwarePart part) {
    setState(() => _selectedPart = part);
    _showSheet(
      (context) => ValueListenableBuilder<HardwareMonitorSnapshot>(
        valueListenable: _service.hardware,
        builder: (context, snapshot, _) {
          final status = snapshot.component(part);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(part.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                part.subtitle,
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
              const SizedBox(height: 18),
              HardwareStatusBadge(health: status.health),
              const SizedBox(height: 12),
              Text(status.detail, style: const TextStyle(height: 1.5)),
              if (status.voltage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'Measured voltage: ${status.voltage!.toStringAsFixed(2)} V',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              const SizedBox(height: 24),
              Text(
                'Connections',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              _wiringRows(part),
              const SizedBox(height: 24),
              Text(
                'What to check',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(part.troubleshooting, style: const TextStyle(height: 1.6)),
              const SizedBox(height: 18),
              Text(
                'A failed check can mean wiring, power, or configuration trouble. It does not confirm physical damage.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSheet(WidgetBuilder builder) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: app.themedColor(context, app.appWhite),
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
            child: builder(context),
          ),
        ),
      ),
    );
  }

  void _showWiring() => _showSheet(
    (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your wiring', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Two separate RS485 channels. Both modules share 5V and ground.',
          style: TextStyle(height: 1.5),
        ),
        for (final part in [
          HardwarePart.max485Soil,
          HardwarePart.max485Npk,
          HardwarePart.soilSensor,
          HardwarePart.npkSensor,
          HardwarePart.battery,
        ]) ...[
          const SizedBox(height: 24),
          Text(
            '${part.title} · ${part == HardwarePart.max485Soil
                ? 'Soil'
                : part == HardwarePart.max485Npk
                ? 'NPK'
                : part.subtitle}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          _wiringRows(part),
        ],
        const SizedBox(height: 20),
        const Text(
          'Use a regulated supply for the ESP32. Check that each 5V MAX485 RO output has level conversion suitable for ESP32 GPIO inputs. Battery sensing requires a safe external voltage divider.',
          style: TextStyle(fontSize: 12, height: 1.6),
        ),
      ],
    ),
  );

  Widget _wiringRows(HardwarePart part) => Column(
    children: [
      for (final row in part.wiring)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: app.themedColor(context, app.appBorder),
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  row.$1,
                  style: const TextStyle(fontSize: 12, height: 1.5),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  row.$2,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Monitoring'),
      actions: [
        IconButton(
          tooltip: 'View wiring',
          onPressed: _showWiring,
          icon: const Icon(Icons.cable_rounded),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      top: false,
      child: ValueListenableBuilder<HardwareMonitorSnapshot>(
        valueListenable: _service.hardware,
        builder: (context, snapshot, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _connection(snapshot),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _summary(
                          'Working',
                          snapshot.count(HardwareHealth.working),
                          HardwareHealth.working,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _summary(
                          'Faults',
                          snapshot.count(HardwareHealth.fault),
                          HardwareHealth.fault,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _summary(
                          'To check',
                          HardwarePart.values.length -
                              snapshot.count(HardwareHealth.working) -
                              snapshot.count(HardwareHealth.fault),
                          snapshot.stale
                              ? HardwareHealth.stale
                              : HardwareHealth.unknown,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Diagram')),
                        ButtonSegment(value: true, label: Text('Components')),
                      ],
                      selected: {_componentsView},
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        textStyle: const WidgetStatePropertyAll(
                          TextStyle(
                            fontFamily: app.appFontSans,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        visualDensity: VisualDensity.comfortable,
                        side: WidgetStatePropertyAll(
                          BorderSide(
                            color: app.themedColor(context, app.appBorder),
                          ),
                        ),
                      ),
                      onSelectionChanged: (selection) =>
                          setState(() => _componentsView = selection.single),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_componentsView)
                    _parts(snapshot)
                  else
                    _panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Device connections',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Two independent RS485 channels',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                          const SizedBox(height: 22),
                          HardwareMonitorDiagram(
                            snapshot: snapshot,
                            selectedPart: _selectedPart,
                            onSelected: _inspect,
                          ),
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Icon(
                                Icons.touch_app_outlined,
                                size: 17,
                                color: Theme.of(context).colorScheme.outline,
                              ),
                              const SizedBox(width: 7),
                              const Expanded(
                                child: Text(
                                  'Tap a part for wiring and checks',
                                  style: TextStyle(fontSize: 11, height: 1.5),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _connection(HardwareMonitorSnapshot snapshot) {
    final color = app.themedColor(
      context,
      snapshot.connected ? app.appLeaf : app.appMutedOlive,
    );
    final time = snapshot.updatedAt == null
        ? null
        : TimeOfDay.fromDateTime(snapshot.updatedAt!).format(context);
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  snapshot.connected
                      ? Icons.bluetooth_connected_rounded
                      : Icons.bluetooth_disabled_rounded,
                  color: color,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      snapshot.connected
                          ? 'ESP32 connected'
                          : 'Waiting for Bluetooth',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      snapshot.connected
                          ? time == null
                                ? 'Waiting for diagnostics'
                                : snapshot.stale
                                ? 'Updates overdue · Last $time'
                                : 'Updated $time · 6 components'
                          : 'Power on your field kit and keep it nearby',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Check now',
                onPressed: snapshot.connected && !_checking
                    ? _checkHardware
                    : null,
                icon: Icon(
                  _checking
                      ? Icons.hourglass_top_rounded
                      : Icons.refresh_rounded,
                  size: 21,
                ),
              ),
            ],
          ),
          if (!snapshot.connected)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: ValueListenableBuilder<String>(
                valueListenable: _service.status,
                builder: (_, status, _) => Text(
                  status,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            ),
          if (snapshot.connected && snapshot.updatedAt == null)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'Install the updated monitoring firmware to receive component checks.',
                style: TextStyle(fontSize: 11, height: 1.5),
              ),
            ),
          if (_requestError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _requestError!,
                style: TextStyle(
                  color: app.themedColor(context, app.appDanger),
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _summary(String label, int value, HardwareHealth health) {
    final color = hardwareHealthColor(context, health);
    return Semantics(
      label:
          '$value ${label.toLowerCase()} out of ${HardwarePart.values.length} components',
      child: _panel(
        padding: 12,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$value',
              key: ValueKey('count-$label'),
              style: TextStyle(
                color: color,
                fontSize: 25,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.outline,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _parts(HardwareMonitorSnapshot snapshot) => _panel(
    padding: 0,
    child: Column(
      children: [
        for (final part in [
          HardwarePart.esp32,
          HardwarePart.max485Soil,
          HardwarePart.soilSensor,
          HardwarePart.max485Npk,
          HardwarePart.npkSensor,
          HardwarePart.battery,
        ]) ...[
          ListTile(
            key: ValueKey('component-${part.id}'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            onTap: () => _inspect(part),
            title: Text(
              part.title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    part.subtitle,
                    style: const TextStyle(fontSize: 11, height: 1.5),
                  ),
                  const SizedBox(height: 6),
                  HardwareStatusBadge(health: snapshot.component(part).health),
                ],
              ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
          ),
          if (part != HardwarePart.battery)
            Divider(
              height: 1,
              indent: 16,
              endIndent: 16,
              color: app.themedColor(context, app.appBorder),
            ),
        ],
      ],
    ),
  );

  Widget _panel({required Widget child, double padding = 16}) => SizedBox(
    width: double.infinity,
    child: Material(
      color: app.themedColor(context, app.appWhite),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: app.themedColor(context, app.appBorder)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    ),
  );
}
