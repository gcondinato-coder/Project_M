# Mangrove hardware monitoring

Open **Monitoring** on Home. The app reuses the ESP32 Bluetooth Classic
connection, displays six components (including two separate MAX485 modules), and requests diagnostics with
`STATUS\n`. Install the updated `esp32_soil_ble/esp32_soil_ble.ino` together
with `hardware_monitor.h` on an original ESP32-WROOM-32. It requires the
Arduino ESP32 core and the ModbusMaster library. ESP32-C3/S3 do not support
this sketch's Bluetooth Classic connection.

## Indicators

- **Green / Working:** a recent check passed. For ESP32 this verifies the
  Bluetooth connection/firmware, not every function on the board.
- **Red / Fault detected:** a probe request failed or configured battery
  voltage is outside its acceptable range. This does not prove damage.
- **Gray / Not verified:** no supported check or insufficient evidence.
- **Gray / Disconnected:** Bluetooth is disconnected; old health is cleared.
- **Amber / Update overdue:** no diagnostic packet for 15 seconds.

Tap either a diagram component or its list entry for live details and checks.
The diagram shows functional connections, not a complete wiring schematic.
Its breadboard illustration sits between the ESP32 and the two MAX485 modules.
It is a passive wiring element; the six device health checks stay independent.

## What works with the existing configuration

The original 7-in-1 soil probe is queried at slave address **1**, baud **4800**, 8N1,
holding registers **0x0000..0x0006**. GPIO16 is RX, GPIO17 is TX, and GPIO4
controls MAX485 #1 DE/RE. These are assumptions already present in this project's
firmware; confirm them against the exact 5-pin probe manual. Prong count does
not identify a sensor's protocol, wiring, or measured parameters.

The monitor polls enabled probes while idle, without starting or saving tests.
Existing START/STOP commands, 20 readings, and final averages are preserved.
During a soil test, its existing sensor transactions supply diagnostic evidence;
monitoring issues no additional Modbus transactions. A separate NPK probe that
has not been checked in 15 seconds returns to unknown during a test.

## Wiring supplied for the two independent channels

| Connection | Soil / MAX485 #1 | NPK / MAX485 #2 |
| --- | --- | --- |
| RO → ESP32 RX | GPIO16 | GPIO26 |
| DI ← ESP32 TX | GPIO17 | GPIO27 |
| DE and RE direction | GPIO4 | GPIO25 |
| VCC | ESP32 5V supply | ESP32 5V supply |
| GND | Common ground | Common ground |
| UART | Serial2 | HardwareSerial(1) |
| Probe yellow wire | Module #1 A | Module #2 A |
| Probe blue wire | Module #1 B | Module #2 B |
| Probe brown wire | Battery positive rail | Battery positive rail |
| Probe black wire | Common ground rail | Common ground rail |

The Letume battery red lead supplies the positive rail; black supplies ground.
The supplied label identifies **11.1V nominal, up to 12.6V**. These are label
ratings, not voltage measurements. Supply the ESP32 through a suitable regulator.

A valid soil response verifies only MAX485 #1's communication path; a valid
NPK response verifies only MAX485 #2's path. The other module cannot be marked
working from that evidence. A module with no reply becomes unknown because
probe power, A/B wiring, or configuration can also explain the missing reply.
A successful read does not verify sensor calibration or every sensing element.

## Configure the separate 3-pin NPK probe

This probe is **disabled by default** until its exact model/settings are known.
Set these macros in the sketch before including `hardware_monitor.h`:

```cpp
#define HW_MONITOR_NPK_ENABLED 1
// Also define HW_MONITOR_NPK_ADDRESS, HW_MONITOR_NPK_START_REGISTER,
// HW_MONITOR_NPK_REGISTER_COUNT, and HW_MONITOR_NPK_BAUD from the probe manual.
```

The NPK reader uses holding-register function 03. Confirm that the probe
supports this function, and choose a diagnostic range returning real registers.
The NPK probe uses its own UART on GPIO26/27 with GPIO25 direction control,
not Serial2. Set `HW_MONITOR_NPK_BAUD` to the probe's baud rate (the fallback
is 4800); the serial format is 8N1. Its address may be 1..247. **Both probes
can use address 1 because their A/B buses are separate.** Keep the two A/B
pairs separate. This firmware does not change probe addresses or replace the
original 7-in-1 soil-test readings with NPK readings.

## Configure Letume battery sensing

This check is **disabled by default**. Bluetooth alone cannot establish battery
voltage or condition, especially if the board also has USB power.

Use a correctly designed external resistor divider, common ground, and input
protection. Never connect 12V directly to an ESP32 GPIO. Keep the ADC input
below 3.0V throughout the full battery/charging/transient range. Power the
ESP32 through a suitable regulated supply, following the board's specification.

Define all of these macros before the monitor include:

| Setting | Value to supply |
| --- | --- |
| `HW_MONITOR_BATTERY_ENABLED` | `1` |
| `HW_BATTERY_ADC_PIN` | Default `34`; choose an available ESP32 ADC1 pin |
| `HW_BATTERY_DIVIDER_RATIO` | `(upper resistance + lower resistance) / lower resistance` |
| `HW_BATTERY_CALIBRATION` | Positive correction factor measured with a multimeter |
| `HW_BATTERY_MIN_VOLTAGE` | Lower acceptable voltage for the actual battery |
| `HW_BATTERY_MAX_VOLTAGE` | Upper acceptable voltage for the actual battery |

The 11.1V nominal / 12.6V maximum label does not provide a discharge cutoff;
configure acceptable limits using the actual battery documentation.
Out-of-range ADC readings report unknown. This measures voltage, not capacity
or battery damage; a floating sense wire can still produce misleading values.

Check module logic voltage too: traditional 5V MAX485 RO outputs need verified
level conversion for the ESP32 input, or use a suitable 3.3V transceiver.
Verify sensor supply specifications, common ground, A/B polarity, termination,
and bus biasing using the actual hardware manuals.

## Bluetooth protocol

Firmware sends one newline-delimited JSON object per report, alongside the
existing soil-test protocol. A complete example:

```json
{"type":"hardware","components":{"npk_sensor":{"status":"unknown","detail":"Configure the NPK model, address and register map"},"soil_sensor":{"status":"working","detail":"Recent valid Modbus response"},"max485_soil":{"status":"working","detail":"Soil response verifies MAX485 #1 communication"},"max485_npk":{"status":"unknown","detail":"NPK diagnostics not configured"},"esp32":{"status":"working","detail":"Firmware and Bluetooth responding"},"battery":{"status":"unknown","detail":"Voltage sensing not configured"}}}
```

Each component reports `working`, `fault`, or `unknown` and a `detail` string.
The battery may include a finite numeric `voltage` in volts. Missing/invalid
components become unknown. Malformed packets are ignored and cannot refresh
the expiry timer. Disconnect/reconnect clears earlier reports and partial input.
Old firmware still supports soil testing. Its former generic `max485` key is
not assigned to either of the two modules because that evidence is ambiguous.

Idle checks are scheduled every five seconds, one Modbus transaction per loop;
status reports are sent at least every three seconds when not blocked by a
Modbus read. ModbusMaster's response timeout can delay a loop iteration.
Repeated reports expire old individual probe observations after 15 seconds.

## Bench verification

1. Connect Bluetooth: ESP32 is green; unconfigured components remain gray.
2. A correctly configured probe should turn green after a valid response.
3. Disconnect that probe: a failed poll turns it red with troubleshooting.
4. A failed soil path must not change the NPK module's health, or vice versa.
   Each module is green only after its own probe replies, otherwise unknown.
5. Disconnect Bluetooth: all six parts show disconnected.
6. Stop telemetry without disconnecting: recent statuses become overdue.
7. Run/stop a normal soil test and verify all 20 readings and final averages.
8. With battery sensing enabled, compare the displayed voltage with a meter.

The default sketch compiles for `esp32:esp32:esp32` with Arduino ESP32 core
3.3.11. The optional NPK/battery branches also pass an ESP32 compiler syntax
check with illustrative configuration values; those values are not saved as
hardware settings. Physical bench verification with the actual probes and
battery is still required.

Protocol and ADC references: [ModbusMaster register API](https://4-20ma.io/ModbusMaster/group__register.html),
[Espressif ADC API](https://docs.espressif.com/projects/arduino-esp32/en/latest/api/adc.html).
Electrical reference: [MAX485 datasheet](https://www.analog.com/media/en/technical-documentation/data-sheets/MAX1487-MAX491.pdf).
