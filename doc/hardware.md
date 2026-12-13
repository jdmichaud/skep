# Hardware

Notes on the hardware skep is developed and tested with. This is not a
list of what skep supports, which [devices.md](devices.md) is: other
dongles and devices are added through drivers and device tables (see
[design.md](design.md)). Cluster and
attribute details come from the Zigbee2MQTT device definitions
(zigbee-herdsman-converters 26.125.0) unless stated otherwise.

## Development coordinator: Sonoff Zigbee 3.0 USB Dongle Plus V2 (ZBDongle-E)

- Radio: Silicon Labs EFR32MG21 according to the label and the product
  name. Our unit answers ASH and EZSP, so it is an EmberZNet network
  co-processor on a Silicon Labs radio; EZSP's version answer does not
  name the chip.
- USB serial bridge: our unit enumerates as `10c4:ea60` and is bound by
  the kernel's `cp210x` driver, so the bridge is a Silicon Labs CP210x
  (most likely a CP2102N), although Sonoff documents a CH9102F
  (`1a86:55d4`) for this model, probably a change between production
  batches. `10c4:ea60` is the generic CP210x id, also used by the
  ZBDongle-P and many unrelated adapters, so it does not identify the
  dongle. The strings programmed into the bridge do:

  ```
  Manufacturer: Itead
  Product: Sonoff Zigbee 3.0 USB Dongle Plus V2
  SerialNumber: b8aeef8b3a1fef11b64250d0639e525b
  ```

  Neither the id nor the strings prove which radio sits behind the
  bridge; only talking to it does.
- Stable device path:
  `/dev/serial/by-id/usb-Itead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_V2_<serial>-if00-port0`.
- Serial settings: 115200 baud, 8N1, no RTS/CTS. The firmware uses
  software flow control: it sends XON about 0.1 s after a reset, as
  builds for XON/XOFF do. RSTACK follows about 1 s after RST. (Measured
  on 2026-11-16 with `zig build probe`.)
- Firmware: our unit runs EmberZNet 6.10.3 build 297, a general
  availability release (stack version 0x6a30), EZSP protocol version 8,
  as early ZBDongle-E units shipped. skep supports it
  (see design.md); Zigbee2MQTT's `ember` driver needs EmberZNet 7.4 or
  newer. `universal-silabs-flasher --device <path> probe` also reports
  the running firmware, and the same tool flashes a new one.
- After forming a network, EmberZNet 6.10.3 refuses `set_value` of
  `STACK_TOKEN_WRITING` (status 0x70), which zigbee-herdsman sends to
  make sure the network is saved; the network is kept across restarts
  anyway. The network it held as delivered, of unknown origin, was
  replaced by skep's on 2026-11-16.
- Keys and frame counters (2026-11-16): `get_key` gives the network key
  and the trust center link key, with their outgoing frame counters.
  The firmware raises its saved network frame counter by 4096 at each
  start (49153, 53250, 57346 over three starts).
- Putting a saved network back (2026-11-16, five times, over a throwaway
  network): `set_value` of `NWK_FRAME_COUNTER` and `APS_FRAME_COUNTER`
  before the security state is accepted, and the network carries on
  from them. `APS_FRAME_COUNTER` after forming is refused (status 0x70),
  and the trust center's counter then reads 0. Set before, at 118784,
  it read 118784 after the restart and the start after it: unlike the
  network counter, it does not move at a start, at least while no frame
  uses it. The sensor came back by itself each time, with a secured
  rejoin within 25 seconds, and went on reporting.
- The network frame counter after a restore, by the value set (4096 ×
  block + offset) and the starts that followed:
  - 157347 (38 + 1699): the next start resumed at 157347 or below,
    under frames already sent; the one after, at 159753 (39 + 9).
  - 262143 (63 + 4095), counted up to 262167 (64 + 23): the next start
    resumed at 262145 (64 + 1), under frames already sent; the one
    after, at 266241 (65 + 1).
  - 362167 (88 + 1719), restarted right after forming: resumed at
    360448 (88 + 0), below the value set; the next start, at 364545.
  - 462848 (113 + 0), restarted right after forming: resumed at 466944
    (114 + 0); counted up to 466968, then the next start resumed at
    471041 (115 + 1).
  So a run that begins with `set_value` saves nothing ahead, and its
  next start can go back below what it sent; a start saves ahead again.
  skep sets a block's start and restarts the dongle once the network is
  formed, as in the last case.
- Network key rotation (2026-11-17), on EmberZNet 6.10.3:
  - `unicastNwkKeyUpdate` was refused for the sleepy sensor, status
    0x18, and taken for the plug and the bulbs.
  - `broadcastNextNetworkKey` was taken. `broadcastNetworkKeySwitch` was
    answered 0x70 (INVALID_CALL), and 0xB8 (TOO_SOON_FOR_SWITCH_KEY) when
    asked again 30 seconds later, yet the dongle was then found holding
    the new key, and the routers had followed it. Hence skep judges a
    switch by the key the dongle holds afterwards, not by its answer.
- Linux pitfall: brltty claims some USB serial ids, including `10c4:ea60`,
  and takes the port away. Remove it if `/dev/ttyUSB0` appears and then
  vanishes.

## ThirdReality Temperature and Humidity Sensor Lite (3RTHS0224Z)

- Battery powered (2 × AAA) sleepy end device. Sensirion sensor, ±0.3 °C,
  ±2 % RH.
- Standard clusters:
  - Power Configuration (0x0001): battery;
  - Temperature Measurement (0x0402): MeasuredValue, int16, 0.01 °C;
  - Relative Humidity Measurement (0x0405): MeasuredValue, uint16, 0.01 %.
- Manufacturer-specific cluster 0xFF01, manufacturer code 0x1407, all
  attributes int16 and writable:
  - 0x0031: temperature calibration in °C;
  - 0x0032: humidity calibration;
  - 0x0033: temperature calibration in °F.
- Pairing: hold the reset button until the LED turns red, then release.
  The LED flashes blue while the sensor is in pairing mode.
- Binding and reporting must be configured right after the sensor joins,
  while it is still awake; afterwards it sleeps most of the time.
- Joining skep's network (2026-11-16): it joins with the well-known link
  key and fails, over and over, if the trust center does not know it.
  Once joined, it obtains its own trust center link key, and reports
  temperature and humidity to the coordinator by itself, before any
  binding or reporting configuration.
- Interviewed by skep (2026-11-16): an end device with its receiver off
  when idle, manufacturer code 0x1407; one endpoint, 1, Home Automation
  device 0x0302 (temperature sensor), input clusters Basic, Power
  Configuration, Identify, Poll Control (0x0020), Temperature and
  Humidity Measurement, output cluster OTA Upgrade. Its Basic cluster
  names it "Third Reality" (no ", Inc", unlike the plug) and
  "3RTHS0224Z".
- It asks for a firmware update every few minutes, and stays awake about
  20 seconds after, polling for the answer: long enough for skep to
  interview and set it up without pairing it again. It accepted the
  three bindings and the reporting configurations, and reports its
  battery percentage in halves of a percent (200 for 100 %).
- Network key rotation (2026-11-17): asleep through it, it was silent for
  the 20 minutes we watched after the switch, and reported on the new
  key the next morning, half a minute after skepd started.

## Aqara LED Bulb T2, E27, RGB CCT (LB-L02D)

- Mains powered, acts as a Zigbee router.
- Speaks Thread (Matter), Zigbee and Bluetooth, and ships in Thread mode.
  It must be switched to Zigbee mode before pairing; see the bulb's manual
  for the procedure.
- Zigbee model ids: `lumi.light.agl001`, `lumi.light.agl003` (E26/E27);
  `agl005`, `agl007` are the GU10 versions. Zigbee2MQTT model `T2_E27`.
- Specifications: about 1100 lm at 6500 K and 950 lm at 2700 K, 10.5 W,
  CRI 90, white from 2000 K to 9000 K.
- Standard clusters:
  - Identify (0x0003), On/Off (0x0006);
  - Level Control (0x0008), including OnTransitionTime (0x0012) and
    OffTransitionTime (0x0013);
  - Color Control (0x0300): colour temperature 111–500 mireds, xy and
    hue/saturation colour.
- Aqara cluster 0xFCC0, manufacturer code 0x115F (Lumi):
  - 0x0515: minimum dimming level, uint8;
  - 0x0516: maximum dimming level, uint8;
  - 0x0517: power-on behaviour, uint8 (0 off, 1 on, 2 reverse,
    3 restore; names as in Zigbee2MQTT);
  - 0x051F: RGB effect, uint32;
  - 0x0520: effect speed, uint8, 0–100 %;
  - 0x0528: transition curve curvature, float;
  - 0x052C: initial brightness of a transition, uint8;
  - 0x0523: colours of the RGB effect, octet string: 0x00, the number
    of colours (1 to 8), then each colour as CIE x and y, each scaled to
    0–65535 and sent high byte first, unlike ZCL integers
    (`lumiRGBEffectColors` in `src/lib/lumi.ts`).
  - More attributes (on/off fade durations) are defined in
    `src/lib/lumi.ts` of zigbee-herdsman-converters.
- Coordinator manufacturer code: zigbee-herdsman presents Lumi's code
  (0x115F) to devices whose IEEE address starts with 0x54ef44 or
  0x04cf8c while they join, because some Aqara devices otherwise miss
  features. Whether the T2 needs this is to be checked on the hardware.
- Reporting: Zigbee2MQTT configures none for this bulb (its `lumiLight`
  extend leaves the generic light's `configureReporting` off), so the bulb
  may not report changes of on/off, level or colour by itself. To check on
  the hardware; if it does not, its state has to be read back after each
  command, and changes made by another controller go unnoticed.

## ThirdReality Smart Color Bulb ZL4, E27 (3RCB02070Z)

- Mains powered Zigbee router. Zigbee only.
- Same firmware family as the ZL1 (3RCB01057Z) and ZL2 (3RCB1095Z);
  Zigbee2MQTT handles the three as one model.
- Specifications: 810 lm, 2700–6500 K, 200–230 V only.
- Standard clusters: On/Off, Level Control, and Color Control with colour
  temperature 142–454 mireds, xy and hue/saturation colour (no enhanced
  hue).
- Manufacturer-specific cluster 0xFF04, manufacturer code 0x1407:
  - 0x0020 `allowBind`, uint8, writable. Writing 1 starts binding the
    light to a controller.
- Known issue, single report: ZL1 bulbs used with Zigbee2MQTT and an EZSP
  dongle collected hidden Touchlink group bindings over a few weeks.
- Two paired with skep (2026-11-17), c4d7fdba7b600000 and
  c4d7fdba6c650000. Pairing mode, from the ZL1's manual: on for at least
  20 s, then off and on 5 times in a row; the bulb cycles through warm
  white, cool white, red, green and blue, then stays warm white, and
  waits 3 minutes to join. Both joined within a minute of being reset.
- Interviewed by skep: a router, manufacturer code 0x1407, Basic cluster
  "Third Reality, Inc" and "3RCB02070Z"; one endpoint, 1, Home Automation
  device 0x0102 (color dimmable light), input clusters Basic, Identify,
  Groups, Scenes, On/Off, Level Control, Color Control and 0xFF04, output
  cluster OTA Upgrade. Out of the box: on, level 254, 454 mireds.
- Right after joining, it sends its On/Off, Level Control and Color
  Control state by itself a few times, at growing intervals (about 1, 2,
  4 and 8 s apart); then nothing, even when commanded, until its clusters
  are bound and their reporting configured, which it accepts. A change of
  colour then comes as one report of CurrentHue, CurrentSaturation,
  CurrentX, CurrentY and ColorTemperatureMireds together.
- Obeys On, Off, Move to Level with On/Off, Move to Color Temperature and
  Move to Hue and Saturation, each answered with a Default Response of
  status 0. ColorTempPhysicalMinMireds and MaxMireds are 142 and 454,
  7042 to 2203 K; a colour temperature outside them is answered with
  status 0 too, and changes nothing.
- Its colours lean green between red and green: at full saturation,
  hue 0° is red, but 24° (orange) looks yellow-green and 60° (yellow)
  green; 120°, 180°, 240° and 300° look as they should. The bulb reports
  the hue it is sent, so it renders it so. Orange shows around 6 to 12°.
  Owners of the ZL1, its firmware family, report the same ("yellow comes
  out green"); firmware 1.00.80, which both bulbs run and the latest the
  release notes list, does not fix it.

## ThirdReality Smart Plug E2, Type F (3RSPE01044BZ)

- Mains powered Zigbee router with energy metering, for Type F (Schuko)
  sockets. Also has Bluetooth. Sold by Vesternet as SKU 3RDZP1SPA1-EU.
  Not to be confused with the Smart Plug E3 (3RSPE02065Z), a different
  model.
- Standard clusters, all on endpoint 1:
  - On/Off (0x0006): OnOff (0x0000); StartUpOnOff (0x4003) for the
    power-on behaviour;
  - Electrical Measurement (0x0B04): RMSVoltage (0x0505), RMSCurrent
    (0x0508), ActivePower (0x050B), PowerFactor (0x0510), ACFrequency
    (0x0300);
  - Metering (0x0702): CurrentSummationDelivered (0x0000), Multiplier
    (0x0301), Divisor (0x0302).
- Scale factors: Zigbee2MQTT reads the plug's multiplier and divisor
  attributes but then replaces them with fixed values, so the reported
  ones are presumably wrong:
  - voltage in V = RMSVoltage / 10;
  - current in A = RMSCurrent / 1000;
  - power in W = ActivePower / 10;
  - energy in kWh = CurrentSummationDelivered / 3 600 000.
- Setup done by Zigbee2MQTT: bind On/Off, Electrical Measurement and
  Metering to the coordinator, then configure reporting:
  - OnOff: every 0–3600 s;
  - ActivePower: every 5–3600 s, or on a change of 10 (1 W);
  - RMSCurrent: every 5–3600 s, or on a change of 50 (0.05 A);
  - RMSVoltage: every 5–3600 s, or on a change of 5 (0.5 V).
- No reporting is configured for the energy total
  (CurrentSummationDelivered), and Zigbee2MQTT does not poll it either.
  To check on the hardware whether the plug reports it by itself; if not,
  skep has to read it periodically.
- Manufacturer-specific cluster 0xFF03, manufacturer code 0x1233
  (ThirdReality's assigned code, unlike the 0x1407 used by the sensor and
  the ZL4 bulb), all attributes writable:
  - 0x0000: reset the energy total, uint8, write 1;
  - 0x0001: countdown before turning off, uint16, seconds;
  - 0x0002: countdown before turning on, uint16, seconds;
  - 0x0010: LED brightness, uint8, 0–100 %;
  - 0x0020: `allowBind`, uint8.
- Supports OTA firmware updates (not in version 1).
- Pairing (2026-11-16): blinking red, it joined skep's network two
  seconds after the window opened, announced itself as a mains-powered
  router, and reported by itself, without binding or reporting
  configured: On/Off at each change and every minute or so, voltage and
  frequency about every 10 seconds while they change, power, current and
  power factor on changes. Each report asks for a Default Response.
- The scale factors above hold: 236.8 V × 0.103 A is 24.4 VA, and the
  12.0 W reported over that is the 0.49 power factor it reported too.
  Switched off, it still reports about 0.5 W and 35 mA.
- Interviewed by skep (2026-11-16): a router, manufacturer code 0x1233;
  endpoint 1, Home Automation device 0x0051 (smart plug), input clusters
  Basic, 0xFF03, Identify, Groups, Scenes, On/Off, Electrical
  Measurement and Metering, output cluster OTA Upgrade; and endpoint 242,
  Green Power (profile 0xA1E0, device 0x0061, output cluster 0x0021).
  Its Basic cluster names it "Third Reality, Inc" and "3RSPE01044BZ". It
  accepted the three bindings and the reporting configurations.
- Network key rotation (2026-11-17): a new key sent to it under its link
  key (`unicastNwkKeyUpdate`, which the dongle took) did not reach it:
  after the switch it no longer answered, while the ZL4 bulbs, sent the
  key the same way, did. It probably has no link key of its own, which
  the trust center keeps for it. A key broadcast under the current one,
  it followed.

## SONOFF Zigbee Thermostatic Radiator Valve (TRVZB)

What is inside it, from its firmware, is in `trvzb.md`.

- Interviewed by skep (2026-12-13): an end device that sleeps,
  manufacturer code 0x1286, manufacturer "SONOFF", model "TRVZB"; one
  endpoint, 1, Home Automation device 0x0301 (thermostat), input clusters
  Basic, Power Configuration, Identify, On/Off, Poll Control (0x0020),
  Thermostat (0x0201), and Sonoff's 0xFC57 and 0xFC11; output clusters
  Time (0x000A) and OTA Upgrade. It joined within 4 seconds of the join
  window opening, while looking for a network, and was interviewed in 5.
- Once joined, it reported by itself, a second apart: the Thermostat
  cluster (SystemMode 4, heat; LocalTemperature 23.60 °C; Occupied
  Heating Setpoint 19.00 °C; ThermostatRunningState 0, idle;
  LocalTemperatureCalibration), On/Off (on), Sonoff's cluster (frost
  protection 7.00 °C, open window off, valve opening degree 100 %,
  temperature sensor internal, external temperature 23.60 °C, motor
  settings), its battery (99 %); then its weekly schedule, one Get Weekly
  Schedule Response per day, unasked: six transitions a day, heat only,
  some repeated to fill the six. Monday to Friday 16 °C from 00:00, 19 °C
  from 07:00, 16 °C from 10:00 (twice), 19 °C from 17:00, 16 °C from
  23:00; Saturday and Sunday 16 °C from 00:00, 19 °C from 07:00 (and three
  times from 10:00), 16 °C from 23:00.
- Set up by skep as the ZCL's thermostats are (2026-12-13): its
  MinHeatSetpointLimit and MaxHeatSetpointLimit are 4 and 35 °C; it
  accepted the Thermostat cluster's and the battery's bindings and the
  reporting of LocalTemperature, OccupiedHeatingSetpoint, SystemMode,
  ThermostatRunningState and BatteryPercentageRemaining, and refused
  PIHeatingDemand's, which it lacks (UNSUPPORTED_ATTRIBUTE), as it lacks
  BatteryVoltage. Sonoff's cluster gave its motor's settings: 175 idle
  steps, 373 closing steps, 2026 mV opening limit, 3200 mV closing limit,
  1345 mV running.
- It reads the time a few seconds after the network comes up: Time and
  LocalTime, the two attributes zigbee-herdsman-converters answers it
  with.
- It refuses Get Weekly Schedule (Default Response UNSUP_CLUSTER_COMMAND,
  0x81), each day asked, as zigbee-herdsman-converters found when it
  added the schedule (its pull request 6443, 2023). It sends its
  schedule by itself instead, a Get Weekly Schedule Response a day,
  once paired and for the days a Set Weekly Schedule changed: nothing
  else tells what it is.
- Its Poll Control cluster: check-in every hour (14400 quarter
  seconds), long poll every 2 s (8), short poll 0.5 s (2), fast poll
  for 10 s (40). Frames sent at once, for its parent to hold, reach it
  within seconds: a read took 1 s, a write 0.2 s. Held until it was
  heard from, as libskep did at first, they waited for its next report,
  which comes when its temperature moves: 8 and over 10 minutes.
- Set Weekly Schedule (2026-12-13): it took its own schedule back, five
  transitions for Monday to Friday and three for the weekend, in 1.5 s
  and 0.3 s, and sent each day back a second apart, Monday first, as a
  Get Weekly Schedule Response of six transitions, the last one repeated
  to fill them. A day changed (three transitions, one at 12:30 and
  17.5 °C) and set back did the same. A set of the away days (bit 7) is
  acknowledged with success, and not sent back: likely ignored.
- Its modes (2026-12-13, in a room at 22 °C): `auto` and `heat` keep the
  setpoint, 19 °C; `off` reads a setpoint of 7 °C, its frost protection,
  and On/Off off; back to `heat`, 19 °C and on again.
- Its clock (2026-12-13): in `auto`, with the day's program set to 16 °C
  and a transition to 17.5 °C at 15:46 local time, three minutes ahead,
  its setpoint read 16 °C until 15:46:36 and 17.5 °C from 15:46:45. It
  keeps the local time skepd gave it, counted from 1970.
- Boost and timer (2026-12-13, firmware 1.4.4): `temporary_mode`,
  `temporary_mode_duration` and `temporary_mode_temperature` are written
  and read back, but writing them starts nothing, whichever comes last:
  with timer, 20 °C and 2 minutes, then boost and 1 minute, in `heat`
  mode, the setpoint stayed 19 °C, the valve idle, and the duration did
  not count down. What starts a mode is not known; the timer's
  temperature reads 0 °C until first written.
- External temperature sensor (2026-12-13): with `temperature_sensor`
  set to external and `external_temperature` written as 17 °C, its
  LocalTemperature read 17 °C and it heated (running state 1) within 12
  s; set back to internal, it read its own 21.9 °C and stopped.
- Its cluster 0xFC57 is not Sonoff's but Amazon's Works With All Hubs
  (zigbee-herdsman's `manuSpecificAmazonWWAH`), settings of the network
  for Amazon's hubs. It refuses reads of its attributes with
  NOT_AUTHORIZED (0x7e). Nothing in it is about heating: skep leaves it
  alone.
- After a restart of skepd, `skep schedule` gives the seven days at once
  from the state, without a frame to the valve.
- Its firmware updated from 1.4.4 to 1.4.9 with `skep update`
  (2026-12-13), the image `trvzb_v1.4.9.ota` of the Koenkk/zigbee-OTA
  index, 332220 bytes, manufacturer code 0x1286, image type 0x2007, its
  SHA-512 that of the index. Times in UTC:
  - 15:59:15 Image Notify; it asked which image 2 s later (running
    0x00001404), and for its first block 14 s after the answer.
  - 15:59:31 to 16:33:29: 6645 blocks of 50 bytes, one every 0.3 s, 34
    minutes. It asks for 63 bytes at most, without a page request.
  - Then 12 minutes without a frame.
  - 16:45:16: it reported all its attributes, sent its whole schedule a
    day a second, and read the time, as after pairing: the second chip
    started anew (see `trvzb.md` for when it reports everything).
  - 16:47:49: Upgrade End Request, status success, 14 minutes after its
    last block; answered, the request ended with status 0.
  - 16:48:02: it rejoined the network, 13 s later, and its Basic cluster
    read SWBuildID "1.4.9", DateCode "20261120".
  - Kept: its schedule, mode (heat), calibration, valve degrees,
    temperature accuracy, child lock and open window settings, poll
    control intervals, and its place on the network (no new join, no
    new setup).
  - Lost: its setpoint, 35 °C before and 20 °C after. And once the radio
    chip restarted, `frost_protection` read 0 °C, though the valve had
    reported 7 °C three minutes earlier, and `external_temperature` 0 °C
    for 21.9 °C: the radio chip's copies of what the second chip has not
    told it again.
- Its settings written and read back (2026-12-13), each to another
  value then to its own: child lock, open window detection, frost
  protection (8 °C), valve opening and closing degrees (90 %),
  temperature accuracy (-0.8 °C), temperature calibration (0.5 °C),
  heating setpoint (19.5 °C). Smart temperature control and the
  temperature sensor's source were written to their own values only.
- zigbee-herdsman-converters answers its reads of the Time cluster with
  seconds since 1970 (`customTimeResponse("1970_UTC")`), not the ZCL's
  2000, and sets its weekly schedule with up to 6 transitions a day, the
  first at 00:00, 4 to 35 °C in steps of 0.5 °C.
