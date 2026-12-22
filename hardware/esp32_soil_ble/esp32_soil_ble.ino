// ESP32 Bluetooth Classic soil tester for the ProjectM Flutter app.
//
// This uses BluetoothSerial (Classic SPP), which is compatible with Android.
// It sends a fresh sensor reading every 2 seconds and a final average after
// 20 samples. START / STOP control tests; STATUS requests hardware diagnostics.
// All commands end with \n. Diagnostics do not create soil-test readings.
//
// Requires an original ESP32 with Bluetooth Classic support. ESP32-C3 and
// ESP32-S3 boards do not provide BluetoothSerial / Classic SPP.

#include <ModbusMaster.h>
#include "BluetoothSerial.h"

// ===================== ESP32 PINS =====================
// MAX485 #1 RO -> ESP32 GPIO16 (original 7-in-1 soil channel)
#define RX_PIN 16
// MAX485 #1 DI -> ESP32 GPIO17
#define TX_PIN 17
// MAX485 #1 DE and RE -> ESP32 GPIO4
#define DE_RE_PIN 4
// MAX485 #2 NPK channel: RO=GPIO26, DI=GPIO27, DE+RE=GPIO25.
// Its independent UART/direction control is defined in hardware_monitor.h.

// ===================== TEST SETTINGS =====================
const int TOTAL_TESTS = 20;
const unsigned long SAMPLE_INTERVAL_MS = 2000UL;
const char *DEVICE_NAME = "ESP32_SoilSensor";

// ===================== OBJECTS =====================
ModbusMaster sensor;
BluetoothSerial SerialBT;

// ===================== TEST STATE =====================
bool testRunning = false;
unsigned long lastSampleMillis = 0;
int completedTests = 0;
int validTests = 0;

float moistureTotal = 0.0;
float phTotal = 0.0;
float salinityTotal = 0.0;
float nitrogenTotal = 0.0;
float phosphorusTotal = 0.0;
float potassiumTotal = 0.0;

String commandBuffer;

// ===================== MAX485 CONTROL =====================
void preTransmission() {
  digitalWrite(DE_RE_PIN, HIGH);
}

void postTransmission() {
  digitalWrite(DE_RE_PIN, LOW);
}

// Optional NPK and battery settings go before this include; see ../README.md.
#include "hardware_monitor.h"

// ===================== TEST HELPERS =====================
void resetTestTotals() {
  completedTests = 0;
  validTests = 0;
  moistureTotal = 0.0;
  phTotal = 0.0;
  salinityTotal = 0.0;
  nitrogenTotal = 0.0;
  phosphorusTotal = 0.0;
  potassiumTotal = 0.0;
}

void sendProgress() {
  SerialBT.print("PROGRESS:");
  SerialBT.print(completedTests);
  SerialBT.print("/");
  SerialBT.println(TOTAL_TESTS);
}

// A complete live packet lets the app update all six fields together.
void sendLiveReading(
  float moisture,
  float ph,
  float salinity,
  uint16_t nitrogen,
  uint16_t phosphorus,
  uint16_t potassium
) {
  String packet = "{\"moisture\":" + String(moisture, 2);
  packet += ",\"ph\":" + String(ph, 2);
  packet += ",\"salinity\":" + String(salinity, 2);
  packet += ",\"nitrogen\":" + String(nitrogen);
  packet += ",\"phosphorus\":" + String(phosphorus);
  packet += ",\"potassium\":" + String(potassium);
  packet += ",\"sample\":" + String(completedTests);
  packet += ",\"total\":" + String(TOTAL_TESTS);
  packet += ",\"valid\":" + String(validTests);
  packet += "}";

  SerialBT.print("LIVE:");
  SerialBT.println(packet);
}

void finishSoilTest() {
  testRunning = false;

  if (validTests == 0) {
    Serial.println("ERROR: No valid sensor readings.");
    SerialBT.println("TEST_FAILED");
    return;
  }

  const float avgMoisture = moistureTotal / validTests;
  const float avgPH = phTotal / validTests;
  const float avgSalinity = salinityTotal / validTests;
  const float avgNitrogen = nitrogenTotal / validTests;
  const float avgPhosphorus = phosphorusTotal / validTests;
  const float avgPotassium = potassiumTotal / validTests;

  Serial.println("FINAL AVERAGE RESULT");
  SerialBT.println("RESULT_BEGIN");

  SerialBT.print("MOISTURE:");
  SerialBT.println(avgMoisture, 2);
  SerialBT.print("PH:");
  SerialBT.println(avgPH, 2);
  SerialBT.print("SALINITY:");
  SerialBT.println(avgSalinity, 2);
  SerialBT.print("N:");
  SerialBT.println(avgNitrogen, 2);
  SerialBT.print("P:");
  SerialBT.println(avgPhosphorus, 2);
  SerialBT.print("K:");
  SerialBT.println(avgPotassium, 2);
  SerialBT.print("VALID_TESTS:");
  SerialBT.println(validTests);

  SerialBT.println("RESULT_END");
  SerialBT.println("TEST_FINISHED");
}

void collectSoilSample() {
  lastSampleMillis = millis();
  completedTests++;

  // Read registers 0x0000 through 0x0006 from Modbus slave address 1.
  const uint8_t result = sensor.readHoldingRegisters(0x0000, 7);
  monitorSoilResult(result);

  if (result == sensor.ku8MBSuccess) {
    const float moisture = sensor.getResponseBuffer(0) / 10.0;
    const uint16_t ec = sensor.getResponseBuffer(2);
    const float ph = sensor.getResponseBuffer(3) / 10.0;
    const uint16_t nitrogen = sensor.getResponseBuffer(4);
    const uint16_t phosphorus = sensor.getResponseBuffer(5);
    const uint16_t potassium = sensor.getResponseBuffer(6);

    // Estimated salinity in ppt derived from the sensor's EC value.
    const float salinity = ec * 0.00064;

    moistureTotal += moisture;
    phTotal += ph;
    salinityTotal += salinity;
    nitrogenTotal += nitrogen;
    phosphorusTotal += phosphorus;
    potassiumTotal += potassium;
    validTests++;

    sendLiveReading(
      moisture,
      ph,
      salinity,
      nitrogen,
      phosphorus,
      potassium
    );
  } else {
    Serial.print("Sensor read failed. Modbus code: ");
    Serial.println(result);
    SerialBT.print("SENSOR_ERROR:");
    SerialBT.println(result);
  }

  sendProgress();

  if (completedTests >= TOTAL_TESTS) {
    finishSoilTest();
  }
}

void startSoilTest() {
  if (testRunning) {
    SerialBT.println("TEST_BUSY");
    return;
  }

  resetTestTotals();
  testRunning = true;
  // The first sample is taken immediately; later samples are every 2 seconds.
  lastSampleMillis = millis() - SAMPLE_INTERVAL_MS;

  Serial.println("STARTING SOIL TEST");
  SerialBT.println("TEST_STARTED");
}

void stopSoilTest() {
  if (testRunning) {
    testRunning = false;
    Serial.println("SOIL TEST STOPPED");
  }
  SerialBT.println("TEST_STOPPED");
}

// This does not block while waiting for a command, so STOP is handled between
// Modbus samples instead of after the entire test has finished.
void handleBluetoothCommands() {
  while (SerialBT.available()) {
    const char received = static_cast<char>(SerialBT.read());
    if (received == '\r') continue;

    if (received == '\n') {
      commandBuffer.trim();
      commandBuffer.toUpperCase();

      if (commandBuffer == "START") {
        startSoilTest();
      } else if (commandBuffer == "STOP") {
        stopSoilTest();
      } else if (commandBuffer == "STATUS") {
        requestHardwareStatus();
      }

      commandBuffer = "";
    } else if (commandBuffer.length() < 32) {
      commandBuffer += received;
    }
  }
}

// ===================== SETUP / LOOP =====================
void setup() {
  Serial.begin(115200);
  delay(1000);

  SerialBT.begin(DEVICE_NAME);

  pinMode(DE_RE_PIN, OUTPUT);
  digitalWrite(DE_RE_PIN, LOW);

  Serial2.begin(4800, SERIAL_8N1, RX_PIN, TX_PIN);
  sensor.begin(1, Serial2);
  sensor.preTransmission(preTransmission);
  sensor.postTransmission(postTransmission);
  setupHardwareMonitoring();

  Serial.println("ESP32 SOIL SENSOR READY");
  Serial.println("Waiting for START command...");
  SerialBT.println("DEVICE_READY");
}

void loop() {
  handleBluetoothCommands();

  if (testRunning && millis() - lastSampleMillis >= SAMPLE_INTERVAL_MS) {
    collectSoilSample();
  }
  pollHardwareMonitoring();
}
