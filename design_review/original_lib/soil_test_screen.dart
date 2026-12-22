import 'package:flutter/material.dart';
import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';

import 'app_theme.dart' as app;
import 'models/mangrove_recommendation.dart';
import 'models/sampling_area.dart';
import 'models/soil_test_record.dart';
import 'services/field_data_store.dart';
import 'services/soil_ble_service.dart';
import 'widgets/three_dot_loading.dart';

class SoilTestScreen extends StatefulWidget {
  const SoilTestScreen({
    super.key,
    required this.area,
    this.isTemporaryHardwareTest = false,
  });

  final SamplingArea area;
  final bool isTemporaryHardwareTest;

  @override
  State<SoilTestScreen> createState() => _SoilTestScreenState();
}

class _SoilTestScreenState extends State<SoilTestScreen> {
  final _formKey = GlobalKey<FormState>();
  final _salinityController = TextEditingController();
  final _phController = TextEditingController();
  final _moistureController = TextEditingController();
  final _nitrogenController = TextEditingController();
  final _phosphorusController = TextEditingController();
  final _potassiumController = TextEditingController();
  final _bleService = SoilBleService();

  bool _saving = false;
  bool _runningTest = false;
  bool _connectingEsp32 = false;
  int _completedReadings = 0;
  int _totalReadings = 20;
  int _testRunId = 0;
  String? _soilType;
  String? _bluetoothStatus;
  MangroveRecommendation? _recommendation;
  bool _hasCheckedRecommendation = false;

  @override
  void dispose() {
    _salinityController.dispose();
    _phController.dispose();
    _moistureController.dispose();
    _nitrogenController.dispose();
    _phosphorusController.dispose();
    _potassiumController.dispose();
    _bleService.dispose();
    super.dispose();
  }

  Future<void> _runTest() async {
    if (_runningTest) return;

    if (widget.isTemporaryHardwareTest) {
      if (!_bleService.isConnected) {
        setState(() => _bluetoothStatus = 'Connect to ESP32_SoilSensor first.');
        return;
      }
      setState(() {
        _runningTest = true;
        _completedReadings = 0;
        _totalReadings = 20;
        _soilType = null;
        _recommendation = null;
        _hasCheckedRecommendation = false;
        _bluetoothStatus = 'Starting the ESP32 soil test…';
      });
      try {
        await _bleService.startTest();
      } on Object catch (error) {
        if (!mounted) return;
        setState(() {
          _runningTest = false;
          _bluetoothStatus = 'Could not start the ESP32 test: $error';
        });
      }
      return;
    }

    if (!(_formKey.currentState?.validate() ?? false)) return;
    final runId = ++_testRunId;
    setState(() => _runningTest = true);
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted || runId != _testRunId) return;

    final recommendation = MangroveRecommendation.findBest(
      salinity: _number(_salinityController),
      ph: _number(_phController),
      soilType: _soilType!,
      moisture: _number(_moistureController),
      nitrogen: _number(_nitrogenController),
      phosphorus: _number(_phosphorusController),
      potassium: _number(_potassiumController),
    );
    setState(() {
      _recommendation = recommendation;
      _hasCheckedRecommendation = true;
      _runningTest = false;
    });
  }

  Future<void> _connectEsp32() async {
    if (_connectingEsp32) return;
    setState(() {
      _connectingEsp32 = true;
      _bluetoothStatus = 'Looking for ESP32_SoilSensor…';
    });
    try {
      final devices = await _bleService.scanForDevices();
      if (!mounted) return;
      if (devices.isEmpty) {
        setState(() => _bluetoothStatus = 'No Bluetooth devices found.');
        return;
      }
      final device = await showModalBottomSheet<BtcDevice>(
        context: context,
        builder: (_) => _BluetoothDevicePicker(devices: devices),
      );
      if (!mounted || device == null) {
        if (mounted) {
          setState(() => _bluetoothStatus = 'Bluetooth connection cancelled.');
        }
        return;
      }
      await _bleService.connectToDevice(
        device,
        onReading: _applySensorReadings,
        onProgress: _handleTestProgress,
        onStatus: _handleBluetoothStatus,
        onTestFinished: _handleTestFinished,
        onConnectionChanged: _handleConnectionChange,
      );
    } on Object catch (error) {
      if (mounted) setState(() => _bluetoothStatus = 'Bluetooth error: $error');
    } finally {
      if (mounted) setState(() => _connectingEsp32 = false);
    }
  }

  Future<void> _disconnectEsp32() async {
    await _bleService.disconnect();
    if (mounted) setState(() => _bluetoothStatus = 'ESP32 disconnected.');
  }

  Future<void> _stopTest() async {
    setState(() {
      _testRunId++;
      _runningTest = false;
      _completedReadings = 0;
      _bluetoothStatus = 'Stopping test…';
    });
    await _bleService.stopTest();
    await _bleService.disconnect();
    if (mounted) {
      setState(
        () => _bluetoothStatus = 'Test stopped. The ESP32 disconnected.',
      );
    }
  }

  void _clearTest() {
    if (_runningTest) return;
    _testRunId++;
    setState(() {
      for (final controller in [
        _salinityController,
        _phController,
        _moistureController,
        _nitrogenController,
        _phosphorusController,
        _potassiumController,
      ]) {
        controller.clear();
      }
      _soilType = null;
      _recommendation = null;
      _hasCheckedRecommendation = false;
      _completedReadings = 0;
      _totalReadings = 20;
    });
  }

  void _handleConnectionChange(bool connected) {
    if (!mounted || connected) return;
    setState(() {
      _runningTest = false;
      _completedReadings = 0;
      _bluetoothStatus = 'ESP32 disconnected.';
    });
  }

  void _handleTestProgress(SoilTestProgress progress) {
    if (!mounted) return;
    setState(() {
      _completedReadings = progress.completed;
      _totalReadings = progress.total;
      _bluetoothStatus = 'Reading ${progress.completed} of ${progress.total}…';
    });
  }

  void _handleBluetoothStatus(String status) {
    if (mounted) setState(() => _bluetoothStatus = status);
  }

  void _handleTestFinished(bool succeeded) {
    if (!mounted || succeeded) return;
    setState(() {
      _runningTest = false;
      _completedReadings = 0;
    });
  }

  void _applySensorReadings(SoilReadings readings) {
    if (!mounted) return;
    setState(() {
      _setReadingControllers(readings);
      if (readings.sampleNumber != null) {
        _completedReadings = readings.sampleNumber!;
      }
      if (readings.totalSamples != null) {
        _totalReadings = readings.totalSamples!;
      }
      if (readings.isFinal) {
        _runningTest = false;
        _completedReadings = _totalReadings;
        _recommendFromReadings();
        _bluetoothStatus = 'ESP32 final average received.';
      } else {
        _bluetoothStatus =
            'Live reading ${readings.sampleNumber ?? ''} received.';
      }
    });
  }

  void _setReadingControllers(SoilReadings readings) {
    if (readings.salinity != null) {
      _salinityController.text = readings.salinity.toString();
    }
    _phController.text = readings.ph.toString();
    _moistureController.text = readings.moisture.toString();
    _nitrogenController.text = readings.nitrogen.toString();
    _phosphorusController.text = readings.phosphorus.toString();
    _potassiumController.text = readings.potassium.toString();
  }

  void _recommendFromReadings() {
    final recommendation = MangroveRecommendation.findBestForParameters(
      salinity: _number(_salinityController),
      ph: _number(_phController),
      moisture: _number(_moistureController),
      nitrogen: _number(_nitrogenController),
      phosphorus: _number(_phosphorusController),
      potassium: _number(_potassiumController),
    );
    _recommendation = recommendation;
    _soilType = recommendation?.soilTypeLabel;
    _hasCheckedRecommendation = true;
  }

  void _resetRecommendation(String _) {
    if (_hasCheckedRecommendation) {
      setState(() {
        _hasCheckedRecommendation = false;
        _recommendation = null;
      });
    }
  }

  double _number(TextEditingController controller) =>
      double.parse(controller.text.trim());

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final record = SoilTestRecord(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      areaId: widget.area.id,
      areaName: widget.area.name,
      recordedAt: DateTime.now(),
      salinity: _number(_salinityController),
      ph: _number(_phController),
      soilType: _soilType,
      moisture: _number(_moistureController),
      nitrogen: _number(_nitrogenController),
      phosphorus: _number(_phosphorusController),
      potassium: _number(_potassiumController),
      recommendedSpecies: _recommendation?.species,
    );
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              decoration: BoxDecoration(
                color: app.appPaper,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: app.appBark.withValues(alpha: 0.22),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.save_outlined, color: app.appLeaf, size: 26),
                  SizedBox(height: 8),
                  Text(
                    'Saving soil test',
                    style: TextStyle(
                      color: app.appBark,
                      fontFamily: app.appFontSerif,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 12),
                  ThreeDotLoading(
                    color: app.appLeaf,
                    dotSize: 7,
                    travelDistance: 4,
                    dotCount: 4,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    try {
      await Future.wait<void>([
        FieldDataStore.saveTest(record),
        Future<void>.delayed(const Duration(seconds: 2)),
      ]);
      if (!mounted) return;
      if (navigator.canPop()) navigator.pop();
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      if (navigator.canPop()) navigator.pop();
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save the soil test: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hardware = widget.isTemporaryHardwareTest;
    return Scaffold(
      backgroundColor: app.appPaper,
      appBar: AppBar(
        title: Text(hardware ? 'Test soil hardware' : 'Record soil test'),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!hardware) ...[
              Text(
                'Test unlocked for ${widget.area.name}. This record is saved only on this phone.',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
            ],
            if (hardware) ...[
              _BluetoothCard(
                connected: _bleService.isConnected,
                connecting: _connectingEsp32,
                running: _runningTest,
                status: _bluetoothStatus,
                onPressed: _bleService.isConnected
                    ? _disconnectEsp32
                    : _connectEsp32,
              ),
              if (_runningTest) ...[
                const SizedBox(height: 14),
                _LiveReadingIndicator(
                  status: _bluetoothStatus ?? 'Waiting for the first reading…',
                  completed: _completedReadings,
                  total: _totalReadings,
                ),
              ],
              const SizedBox(height: 18),
            ],
            Form(
              key: _formKey,
              child: hardware ? _hardwareResults() : _manualFields(),
            ),
            const SizedBox(height: 14),
            _actions(hardware),
            if (_hasCheckedRecommendation) ...[
              const SizedBox(height: 14),
              _RecommendationCard(recommendation: _recommendation),
              const SizedBox(height: 14),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save test on this phone'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _hardwareResults() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Soil test parameters',
        style: TextStyle(
          fontFamily: app.appFontSerif,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 10),
      _MetricGrid(
        parameters: [
          _Parameter('Salinity', _value(_salinityController, 'ppt')),
          _Parameter('pH', _value(_phController, '')),
          _Parameter('Moisture', _value(_moistureController, '%')),
          _Parameter('N', _value(_nitrogenController, 'mg/kg')),
          _Parameter('P', _value(_phosphorusController, 'mg/kg')),
          _Parameter('K', _value(_potassiumController, 'mg/kg')),
        ],
      ),
      const SizedBox(height: 8),
      _SoilTypeCard(value: _soilType),
    ],
  );

  Widget _manualFields() => Column(
    children: [
      _ReadingField(
        controller: _salinityController,
        label: 'Salinity (ppt)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _phController,
        label: 'pH',
        onChanged: _resetRecommendation,
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _soilType,
          decoration: const InputDecoration(labelText: 'Soil type'),
          items: const [
            DropdownMenuItem(value: 'sandy clay', child: Text('Sandy clay')),
            DropdownMenuItem(value: 'clay loam', child: Text('Clay loam')),
          ],
          onChanged: (value) => setState(() {
            _soilType = value;
            _hasCheckedRecommendation = false;
            _recommendation = null;
          }),
          validator: (value) => value == null ? 'Choose the soil type.' : null,
        ),
      ),
      _ReadingField(
        controller: _moistureController,
        label: 'Soil moisture (%)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _nitrogenController,
        label: 'Soil nitrogen (mg/kg)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _phosphorusController,
        label: 'Soil phosphorus (mg/kg)',
        onChanged: _resetRecommendation,
      ),
      _ReadingField(
        controller: _potassiumController,
        label: 'Soil potassium (mg/kg)',
        onChanged: _resetRecommendation,
      ),
    ],
  );

  Widget _actions(bool hardware) => Column(
    children: [
      SizedBox(
        height: 38,
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _runningTest || (hardware && !_bleService.isConnected)
              ? null
              : _runTest,
          icon: _runningTest
              ? const ThreeDotLoading(color: app.appLeaf)
              : const Icon(Icons.science_outlined),
          label: Text(_runningTest ? 'Reading soil…' : 'Run test'),
        ),
      ),
      if (hardware) ...[
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 38,
                child: OutlinedButton(
                  onPressed: _runningTest ? null : _clearTest,
                  child: const Text('Clear'),
                ),
              ),
            ),
            if (_runningTest) ...[
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _stopTest,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Stop'),
                ),
              ),
            ],
          ],
        ),
      ],
    ],
  );

  String _value(TextEditingController controller, String unit) {
    final value = double.tryParse(controller.text.trim());
    if (value == null) return '—';
    final text = value.toStringAsFixed(1);
    return unit.isEmpty ? text : '$text $unit';
  }
}

class _LiveReadingIndicator extends StatelessWidget {
  const _LiveReadingIndicator({
    required this.status,
    required this.completed,
    required this.total,
  });

  final String status;
  final int completed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final progress = total == 0
        ? 0.0
        : (completed / total).clamp(0.0, 1.0).toDouble();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: app.appLeaf.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: app.appSage),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sensors_rounded, color: app.appLeaf),
              const SizedBox(width: 9),
              const Text(
                'Collecting live readings',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              const ThreeDotLoading(color: app.appLeaf),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            status,
            style: TextStyle(color: app.appBark.withValues(alpha: 0.72)),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 350),
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 7,
                color: app.appLeaf,
                backgroundColor: app.appSage.withValues(alpha: 0.35),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$completed of $total samples',
            style: const TextStyle(
              color: app.appMutedOlive,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _BluetoothCard extends StatelessWidget {
  const _BluetoothCard({
    required this.connected,
    required this.connecting,
    required this.running,
    required this.status,
    required this.onPressed,
  });

  final bool connected;
  final bool connecting;
  final bool running;
  final String? status;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: app.appWhite,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: app.appBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              connected
                  ? Icons.bluetooth_connected_rounded
                  : Icons.bluetooth_disabled_rounded,
              color: connected ? app.appLeaf : app.appMutedOlive,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                status ??
                    (connected
                        ? 'ESP32 connected. Tap Run test.'
                        : 'Connect the ESP32 to start a live test.'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: connecting || running ? null : onPressed,
          icon: Icon(
            connecting
                ? Icons.bluetooth_searching_rounded
                : connected
                ? Icons.bluetooth_disabled_rounded
                : Icons.bluetooth_connected_rounded,
          ),
          label: Text(
            connecting
                ? 'Connecting…'
                : connected
                ? 'Disconnect ESP32'
                : 'Connect ESP32',
          ),
        ),
      ],
    ),
  );
}

class _BluetoothDevicePicker extends StatelessWidget {
  const _BluetoothDevicePicker({required this.devices});
  final List<BtcDevice> devices;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .62,
      child: Column(
        children: [
          const ListTile(
            leading: Icon(Icons.bluetooth_searching_rounded),
            title: Text('Choose your ESP32'),
            subtitle: Text('Tap the ESP32 that is sending soil readings.'),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              itemCount: devices.length,
              itemBuilder: (context, index) {
                final device = devices[index];
                return ListTile(
                  leading: const Icon(Icons.bluetooth_rounded),
                  title: Text(
                    device.displayName.isEmpty
                        ? 'Unnamed Bluetooth device'
                        : device.displayName,
                  ),
                  subtitle: Text(device.address),
                  onTap: () => Navigator.of(context).pop(device),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _ReadingField extends StatelessWidget {
  const _ReadingField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
      validator: (value) => double.tryParse(value?.trim() ?? '') == null
          ? 'Enter a numeric reading.'
          : null,
    ),
  );
}

class _Parameter {
  const _Parameter(this.label, this.value);
  final String label;
  final String value;
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.parameters});
  final List<_Parameter> parameters;

  @override
  Widget build(BuildContext context) {
    final primaryParameters = parameters.take(3).toList();
    final nutrientParameters = parameters.skip(3).toList();

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var index = 0; index < primaryParameters.length; index++) ...[
              Expanded(child: _MetricCard(parameter: primaryParameters[index])),
              if (index != primaryParameters.length - 1)
                const SizedBox(width: 10),
            ],
          ],
        ),
        if (nutrientParameters.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (var index = 0; index < nutrientParameters.length; index++) ...[
            _NutrientMetricRow(parameter: nutrientParameters[index]),
            if (index != nutrientParameters.length - 1)
              const SizedBox(height: 6),
          ],
        ],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.parameter});
  final _Parameter parameter;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 1,
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: app.appWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: app.appSage.withValues(alpha: 0.70)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            parameter.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: app.appMutedOlive,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              parameter.value,
              style: const TextStyle(
                color: app.appBark,
                fontFamily: app.appFontSerif,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _NutrientMetricRow extends StatelessWidget {
  const _NutrientMetricRow({required this.parameter});

  final _Parameter parameter;

  @override
  Widget build(BuildContext context) {
    final hasReading = parameter.value != '—';
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: app.appWhite,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: app.appSage.withValues(alpha: 0.70)),
      ),
      child: Row(
        children: [
          Text(
            parameter.label,
            style: const TextStyle(
              color: app.appBark,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (hasReading) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                parameter.value,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: app.appBark,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SoilTypeCard extends StatelessWidget {
  const _SoilTypeCard({required this.value});
  final String? value;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: app.appLeaf.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Compatible soil type',
          style: TextStyle(
            color: app.appMutedOlive,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value ?? 'Waiting for ESP32 result…',
          style: const TextStyle(
            fontFamily: app.appFontSerif,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.recommendation});
  final MangroveRecommendation? recommendation;

  @override
  Widget build(BuildContext context) {
    if (recommendation == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: app.appSand.withValues(alpha: .15),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Text(
          'No exact mangrove match was found for these parameters.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: app.appLeaf.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: app.appSage),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset(
            recommendation!.imagePath,
            height: 160,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 100,
              child: Center(child: Icon(Icons.eco_outlined, size: 46)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Best mangrove for these parameters',
                  style: TextStyle(
                    color: app.appLeaf,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  recommendation!.species,
                  style: const TextStyle(
                    fontFamily: app.appFontSerif,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Compatible soil type: ${recommendation!.soilTypeLabel}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
