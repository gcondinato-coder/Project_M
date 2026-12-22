#pragma once

#include <math.h>
#include <stdio.h>
#include <HardwareSerial.h>

// The existing soil firmware uses slave 1, holding registers 0x0000..0x0006.
#ifndef HW_MONITOR_SOIL_ENABLED
#define HW_MONITOR_SOIL_ENABLED 1
#endif

// Enable only after confirming the separate NPK probe's actual manual.
// Its prong count alone does not establish an address or register map.
#ifndef HW_MONITOR_NPK_ENABLED
#define HW_MONITOR_NPK_ENABLED 0
#endif
#if HW_MONITOR_NPK_ENABLED
#ifndef HW_MONITOR_NPK_BAUD
#define HW_MONITOR_NPK_BAUD 4800
#endif
#ifndef HW_MONITOR_NPK_ADDRESS
#error "Define the NPK probe's Modbus slave address on its separate bus."
#endif
#ifndef HW_MONITOR_NPK_START_REGISTER
#error "Define the NPK probe's first diagnostic holding register."
#endif
#ifndef HW_MONITOR_NPK_REGISTER_COUNT
#error "Define the NPK diagnostic holding-register count."
#endif
static_assert(HW_MONITOR_NPK_ADDRESS >= 1 && HW_MONITOR_NPK_ADDRESS <= 247,
              "NPK address must be 1..247 on its independent RS485 bus.");
static_assert(HW_MONITOR_NPK_BAUD > 0,
              "Configure the NPK baud rate from the actual probe manual.");
static_assert(HW_MONITOR_NPK_REGISTER_COUNT >= 1 &&
              HW_MONITOR_NPK_REGISTER_COUNT <= 64,
              "NPK register count must fit the ModbusMaster response buffer.");
static_assert(HW_MONITOR_NPK_START_REGISTER >= 0 &&
              HW_MONITOR_NPK_START_REGISTER +
              HW_MONITOR_NPK_REGISTER_COUNT <= 65536UL,
              "NPK holding-register range is invalid.");
#endif

// Requires an external voltage divider and explicitly configured limits.
#ifndef HW_MONITOR_BATTERY_ENABLED
#define HW_MONITOR_BATTERY_ENABLED 0
#endif
#ifndef HW_BATTERY_ADC_PIN
#define HW_BATTERY_ADC_PIN 34
#endif
#if HW_MONITOR_BATTERY_ENABLED
#ifndef HW_BATTERY_DIVIDER_RATIO
#error "Define the ratio of the actual external battery voltage divider."
#endif
#ifndef HW_BATTERY_CALIBRATION
#error "Define the battery calibration factor after checking with a meter."
#endif
#ifndef HW_BATTERY_MIN_VOLTAGE
#error "Define the minimum voltage appropriate for the actual battery."
#endif
#ifndef HW_BATTERY_MAX_VOLTAGE
#error "Define the maximum voltage appropriate for the actual battery."
#endif
static_assert(HW_BATTERY_DIVIDER_RATIO > 1.0f && HW_BATTERY_CALIBRATION > 0.0f,
              "Configure a safe external divider and positive calibration.");
static_assert(HW_BATTERY_MIN_VOLTAGE > 0.0f &&
              HW_BATTERY_MAX_VOLTAGE > HW_BATTERY_MIN_VOLTAGE,
              "Configure a valid battery voltage range.");
static_assert(HW_BATTERY_ADC_PIN == 32 || HW_BATTERY_ADC_PIN == 33 ||
              HW_BATTERY_ADC_PIN == 34 || HW_BATTERY_ADC_PIN == 35 ||
              HW_BATTERY_ADC_PIN == 36 || HW_BATTERY_ADC_PIN == 39,
              "Select an available ADC1 pin on the ESP32-WROOM-32.");
#endif

namespace MangroveHardware {

// MAX485 #2 has a separate UART and direction pin from the original soil bus.
static constexpr uint8_t NPK_RX_PIN = 26;
static constexpr uint8_t NPK_TX_PIN = 27;
static constexpr uint8_t NPK_DE_RE_PIN = 25;

static constexpr uint32_t POLL_INTERVAL_MS = 5000;
static constexpr uint32_t REPORT_INTERVAL_MS = 3000;
static constexpr uint32_t FRESHNESS_MS = 15000;

struct Probe {
  bool checked = false;
  uint8_t result = 0;
  uint32_t checkedAt = 0;
};

struct Display {
  const char *status;
  const char *detail;
};

#if HW_MONITOR_NPK_ENABLED
static ModbusMaster npkSensor;
static HardwareSerial npkSerial(1);

static void npkPreTransmission() { digitalWrite(NPK_DE_RE_PIN, HIGH); }
static void npkPostTransmission() { digitalWrite(NPK_DE_RE_PIN, LOW); }
#endif
static Probe soil;
static Probe npk;
static bool connected = false;
static bool requested = false;
static uint8_t pending = 0;
static uint32_t lastPollAt = 0;
static uint32_t lastReportAt = 0;

static void clearObservations() {
  soil = Probe();
  npk = Probe();
  pending = 0;
}

static void record(Probe &probe, uint8_t result) {
  probe.checked = true;
  probe.result = result;
  probe.checkedAt = millis();
}

static bool fresh(const Probe &probe, uint32_t now) {
  return probe.checked && uint32_t(now - probe.checkedAt) < FRESHNESS_MS;
}

static const char *failureDetail(uint8_t result) {
  if (result == ModbusMaster::ku8MBResponseTimedOut) {
    return "Not responding; check power, wiring and slave address";
  }
  if (result == ModbusMaster::ku8MBInvalidCRC) {
    return "Invalid reply; check bus wiring and electrical interference";
  }
  if (result > 0 && result < 0x80) {
    return "Request rejected; check sensor model and register map";
  }
  return "No valid reply; check sensor, wiring and configuration";
}

static Display probeDisplay(const Probe &probe, bool enabled,
                            bool isNpk, uint32_t now) {
  if (!enabled) {
    return {"unknown", isNpk
        ? "Configure the NPK model, address and register map"
        : "Soil diagnostics disabled"};
  }
  if (!fresh(probe, now)) {
    return {"unknown", testRunning
        ? "Not checked recently during soil test"
        : "Waiting for a fresh Modbus check"};
  }
  if (probe.result == ModbusMaster::ku8MBSuccess) {
    return {"working", "Recent valid Modbus response"};
  }
  return {"fault", failureDetail(probe.result)};
}

static void emitReport() {
  if (!SerialBT.hasClient()) return;
  const uint32_t now = millis();
  const Display soilState = probeDisplay(soil, HW_MONITOR_SOIL_ENABLED, false, now);
  const Display npkState = probeDisplay(npk, HW_MONITOR_NPK_ENABLED, true, now);
  const bool soilReplies = HW_MONITOR_SOIL_ENABLED && fresh(soil, now) &&
      soil.result == ModbusMaster::ku8MBSuccess;
  const bool npkReplies = HW_MONITOR_NPK_ENABLED && fresh(npk, now) &&
      npk.result == ModbusMaster::ku8MBSuccess;
  const Display soilBusState = soilReplies
      ? Display{"working", "Soil response verifies MAX485 #1 communication"}
      : Display{"unknown", "No soil reply; check MAX485 #1, wiring and power"};
  const Display npkBusState = npkReplies
      ? Display{"working", "NPK response verifies MAX485 #2 communication"}
      : Display{"unknown", HW_MONITOR_NPK_ENABLED
          ? "No NPK reply; check MAX485 #2, wiring and power"
          : "NPK diagnostics not configured"};
  Display batteryState = {"unknown", "Voltage sensing not configured"};
  char voltageField[48] = "";

#if HW_MONITOR_BATTERY_ENABLED
  uint32_t totalMillivolts = 0;
  for (uint8_t i = 0; i < 8; ++i) {
    totalMillivolts += analogReadMilliVolts(HW_BATTERY_ADC_PIN);
  }
  const float adcMillivolts = totalMillivolts / 8.0f;
  const float voltage = adcMillivolts / 1000.0f *
      HW_BATTERY_DIVIDER_RATIO * HW_BATTERY_CALIBRATION;
  if (!isfinite(voltage) || adcMillivolts >= 3000.0f || adcMillivolts < 150.0f) {
    batteryState = {"unknown", "ADC outside measurement range; check voltage sensing"};
  } else {
    snprintf(voltageField, sizeof(voltageField), ",\"voltage\":%.2f", voltage);
    batteryState = voltage < HW_BATTERY_MIN_VOLTAGE || voltage > HW_BATTERY_MAX_VOLTAGE
        ? Display{"fault", "Voltage outside the configured battery range"}
        : Display{"working", "Voltage within the configured battery range"};
  }
#endif

  // These detail literals contain no JSON control characters.
  char report[1300];
  const int length = snprintf(report, sizeof(report),
      "{\"type\":\"hardware\",\"components\":{"
      "\"npk_sensor\":{\"status\":\"%s\",\"detail\":\"%s\"},"
      "\"soil_sensor\":{\"status\":\"%s\",\"detail\":\"%s\"},"
      "\"max485_soil\":{\"status\":\"%s\",\"detail\":\"%s\"},"
      "\"max485_npk\":{\"status\":\"%s\",\"detail\":\"%s\"},"
      "\"esp32\":{\"status\":\"working\",\"detail\":\"Firmware and Bluetooth responding\"},"
      "\"battery\":{\"status\":\"%s\",\"detail\":\"%s\"%s}}}",
      npkState.status, npkState.detail, soilState.status, soilState.detail,
      soilBusState.status, soilBusState.detail, npkBusState.status, npkBusState.detail,
      batteryState.status, batteryState.detail,
      voltageField);
  if (length > 0 && size_t(length) < sizeof(report)) {
    SerialBT.println(report);
    lastReportAt = now;
  }
}

static void setup() {
  clearObservations();
  connected = false;
  requested = false;
  lastPollAt = millis() - POLL_INTERVAL_MS;
  lastReportAt = millis() - REPORT_INTERVAL_MS;
  pinMode(NPK_DE_RE_PIN, OUTPUT);
  digitalWrite(NPK_DE_RE_PIN, LOW);
#if HW_MONITOR_NPK_ENABLED
  npkSerial.begin(HW_MONITOR_NPK_BAUD, SERIAL_8N1, NPK_RX_PIN, NPK_TX_PIN);
  npkSensor.begin(HW_MONITOR_NPK_ADDRESS, npkSerial);
  npkSensor.preTransmission(npkPreTransmission);
  npkSensor.postTransmission(npkPostTransmission);
#endif
#if HW_MONITOR_BATTERY_ENABLED
  pinMode(HW_BATTERY_ADC_PIN, INPUT);
  analogSetPinAttenuation(HW_BATTERY_ADC_PIN, ADC_11db);
#endif
}

static void poll() {
  if (!SerialBT.hasClient()) {
    if (connected) clearObservations();
    connected = false;
    return;
  }
  if (!connected) {
    clearObservations();
    connected = true;
    requested = true;
  }
  const uint32_t now = millis();
  if (requested || (pending == 0 && uint32_t(now - lastPollAt) >= POLL_INTERVAL_MS)) {
    requested = false;
    lastPollAt = now;
    if (!testRunning) {
      pending = (HW_MONITOR_SOIL_ENABLED ? 1 : 0) | (HW_MONITOR_NPK_ENABLED ? 2 : 0);
    }
    emitReport();
  }
  if (testRunning) {
    pending = 0;
    if (uint32_t(millis() - lastReportAt) >= REPORT_INTERVAL_MS) emitReport();
    return;
  }
  // At most one blocking Modbus request per main-loop iteration.
  if (pending & 1) {
    pending &= ~uint8_t(1);
    record(soil, sensor.readHoldingRegisters(0x0000, 7));
    emitReport();
    return;
  }
  if (pending & 2) {
    pending &= ~uint8_t(2);
#if HW_MONITOR_NPK_ENABLED
    record(npk, npkSensor.readHoldingRegisters(
        HW_MONITOR_NPK_START_REGISTER, HW_MONITOR_NPK_REGISTER_COUNT));
#endif
    emitReport();
    return;
  }
  if (uint32_t(millis() - lastReportAt) >= REPORT_INTERVAL_MS) emitReport();
}
} // namespace MangroveHardware

inline void setupHardwareMonitoring() { MangroveHardware::setup(); }
inline void pollHardwareMonitoring() { MangroveHardware::poll(); }
inline void requestHardwareStatus() { MangroveHardware::requested = true; }
inline void monitorSoilResult(uint8_t result) {
#if HW_MONITOR_SOIL_ENABLED
  MangroveHardware::record(MangroveHardware::soil, result);
#else
  (void)result;
#endif
}
