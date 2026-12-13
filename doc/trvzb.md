# SONOFF TRVZB: what is inside

Notes on the TRVZB's firmware, taken while reading it, to learn why the
valve refuses Get Weekly Schedule and what else it can tell. What it does
on the network is in `hardware.md`. Addresses are those the code runs
at; "file" offsets are in the files named. What is inferred rather than
read is said so.

## The valve

- The one tested: IEEE 6083dafffe239bc2. Its Basic cluster (2026-12-13):
  SWBuildID "1.4.4", DateCode "20251229", ApplicationVersion 0;
  StackVersion and HWVersion unsupported. Updated the same day with
  `skep update` to SWBuildID "1.4.9", DateCode "20261120"
  (`hardware.md` tells how it went).

## The firmware image

- Sonoff's updates are in the zigbee-OTA collection that Zigbee2MQTT
  uses (`github.com/Koenkk/zigbee-OTA`, `index.json`). The newest
  (2026-12-13) is `images/Sonoff/trvzb_v1.4.9.ota`, 332220 bytes, file
  version 0x00001409; its notes fix the hysteresis thresholds and Smart
  Adaptive Mode, nothing about schedules.
- Zigbee OTA header: manufacturer 0x1286, image type 0x2007, stack
  version 2, header string `vers:00001409,00001301`: the radio chip's
  version, 1.4.9, then the second chip's, 1.3.1.
- Two sub-elements:
  - 0x0000, the upgrade image, 268956 bytes: a Silicon Labs Gecko
    Bootloader file (GBL version 3), so the radio chip is a Silicon Labs
    EFR32. Encrypted and signed (type flags 0x101): a header, an
    encryption header, four encrypted program data tags, a 64-byte
    signature, an end tag. 8.00 bits of entropy a byte: nothing of it can
    be read without the valve's key, and a changed image would fail its
    signature.
  - 0xF000, Sonoff's own, 63196 bytes, not encrypted: the second chip's
    firmware. Big-endian: a count (2), then an offset and a size each
    (0x14, 0x7b64; 0x7b78, 0x7b64): two builds of version 1.3.1, made on
    4 January 2026 at 09:12:20 and 09:12:32, one linked at 0x400 and one
    at 0x8000 (reset vectors 0x4d9 and 0x80d9). Two flash slots, so that
    the chip can update itself and keep a working copy; the first 1 KB
    is presumably its bootloader.

## Two chips

- The radio chip runs Zigbee. The second chip, a small ARM Cortex-M0
  class microcontroller, runs the valve: its strings name a motor test,
  an RTC crystal, a power model, a factory command line; its data holds
  a 7-segment font (the display) and the days of each month (the
  calendar). It is the brain; the radio chip translates.
- They talk over a serial line, in Tuya's serial protocol for an MCU
  behind a Zigbee module: the second chip answers the product query with
  `{"p":"2dpplnsn","v":"1.3.1"}`, Tuya's format for a product ID and a
  version, and exchanges numbered data points ("dp_id" in its strings).
  The radio chip maps them to and from the ZCL clusters the valve
  presents.

## The second chip's firmware (build at 0x400)

All of what follows is from `mcu0.bin`, the first build: file offset +
0x400 = address. It is the second chip's firmware that comes with radio
firmware 1.4.9, which the valve tested runs since its update: the
update gives both chips their part, the second chip's first, which then
starts anew and reports everything, minutes before the radio chip says
the update ended and restarts.

- Thumb-1 code, initial stack pointer 0x20000FD8: about 4 KB of RAM.
  31588 bytes of code and data.
- Built with Keil MDK's ARM compiler: the reset handler (0x4d8) calls
  SystemInit then `__main`, which copies and clears RAM from the
  scatter-load table at 0x7d08:

  | Load at | Runs at | Size | By |
  |---|---|---|---|
  | 0x7d48 | 0x20000000 | 0xc0 | copy (0xf6c) |
  | 0x7e08 | 0x20000100 | 0x114 | copy (0xf6c) |
  | 0x7f1c | 0x20000280 | 0x1d8 | 0x6f0 |
  | 0x7f64 | 0x20000458 | 0xb80 | zeroed (0xf7c) |

  The code copied to 0x20000100 runs from RAM: flash writes (the flash
  controller's 0x55, 0xAA unlock writes, at 0x7e28 in flash), the SysTick
  handler (0x200001a0) and the serial receive interrupt (0x200001b4).
- `switch` statements go through Keil's `__ARM_common_switch8` (0xf20):
  the value in r3, then after the call a count n, n case offsets and the
  default's, each target being the table's address + 1 + 2 × offset.
  mosura, as Ghidra, reads these tables as code, and its analysis then
  misses the functions after them: given every `BL` target of the image
  as an entry (`-o load.entries=`), it finds 352 functions instead of
  259. The case handlers themselves still have to be disassembled from
  the raw bytes.
- Code is also reached through pointers: callbacks registered at start
  (0x4f88), timers armed with 0x65dc (callback, milliseconds, 0).

## The serial protocol with the radio chip

Tuya's serial protocol between a Zigbee module and an MCU, as this chip
implements it.

- A frame: `55 AA`, version 2, a 16-bit sequence number, the command, a
  16-bit length, the data, a checksum (0x52b8, over all bytes before it),
  multi-byte fields most significant byte first.
- Receive: the serial interrupt (vector IRQ 8, running from RAM at
  0x200001b4) stores each byte in a 200-byte ring buffer at 0x20000498
  (indices at 0x200002b0); 0x24c4 takes one out. 0x5bb4 gathers them,
  finds `55 AA 02`, checks the length (9 bytes and the data, 200 at
  most) and the checksum, and gives the frame to 0x50fc.
- Send: 0x611c (command, data length), the data already in the send
  buffer. Until the radio chip says the valve is on a network, only
  commands 0x0b to 0x0e go out.
- A data point, in commands 4, 5 and 6: its number, its type, a 16-bit
  length, its value.

Commands from the radio chip, by 0x50fc's switch on byte 5:

| Command | What the chip does |
|---|---|
| 0x01 | Answers 0x01 with `{"p":"2dpplnsn","v":"1.3.1"}` (or 0x26, 14 bytes, in a factory state) |
| 0x02 | Network status, data byte 0: once the chip is ready (0x4c84 gives 4), handled by 0x5a88 as 0x20 is, and acknowledged with 0x02; before, acknowledged only |
| 0x04 | Data points to apply: each record goes to 0x5364, which applies it and reports it back with command 5 |
| 0x06 | The radio chip's acknowledgement of a report: on failure, the data point is reported again, three times at most |
| 0x08 | Stores data byte 1 if data byte 0 is not 0 (not read further) |
| 0x0b, 0x0c, 0x0d | Firmware update (0x52d4, 0x59d8, 0x5838; not read) |
| 0x20 | Network status, data byte 0, handled by 0x5a88 |
| 0x24 | The time (0x56a4; not read) |
| 0x25 | Answers 0x25 with 2 |
| 0xe0 | Answers 0xe0 with one byte |
| 0xe1 | Reports data points 4, 3, 2 and 14 |
| others | Ignored, without an answer: 0x00, 0x03, 0x05, 0x07, 0x09, 0x0a and any not named |

The chip sends its own data points with command 6, which the radio chip
acknowledges with 6, and those it was sent with command 5. It asks the
network status with 0x20, without data (0x64f4).

## When the chip reports its data points

- 0x5ef4 (data point, command) reports one: 0x5294 looks its type up in
  the table at 0x7bac, then a branch per data point writes the value.
  Data points 101 to 107 share one branch (0x6010), a raw value whose
  length 0x5c90 computes for the data point.
- A 64-bit mask at 0x20000388 marks those to report, a bit each (the
  table at 0x7900). 0x4fb8 (low word, high word) sets bits and arms a
  timer; the timer's callback, 0x5034, reports every marked data point
  whose bit is in the low word, and one of those in the high word per
  run, 200 ms apart, clearing each bit. Nothing goes out until the radio
  chip is on a network (the flag at 0x20000380, 0x50d4).
- Local changes mark their own data points, with constants (from the
  motor, the buttons, the sensor; not read further): none marks bits 32
  to 38, those of data points 101 to 107.
- 0x3f20 marks them all: the low word and 0x7f in the high word, every
  data point, the schedule's included. It is a callback, registered at
  start (0x5ce4, stored at 0x20000420), which 0x5a88 calls with the new
  network status when a network status (command 0x02 or 0x20) differs
  from the last one; it marks them all when the status is 1.
- So the schedule leaves the chip in two cases only: all of it when the
  network status changes to 1, as when the valve is paired; and a day at
  a time, with command 5, when the radio chip sets that day (command 4).
  That is what zigbee-herdsman-converters saw on the network. Nothing
  else the radio chip sends makes this chip report a data point, but
  0xe1's four.
- The valve rejoined the network on 2026-12-13 at 12:31 (its Device
  Announce in skepd's log) and did not send its schedule: a rejoin did
  not change the status the radio chip gives this chip.

## Data points

The firmware lists 42 data points twice, in almost the same order: with
their Tuya type at 0x7bac (two bytes each), and with their bit in the
"to report" mask at 0x7900 (16-byte records: the 64-bit mask, then the
data point). Types: raw, bool, value (32-bit), enum, bitmap. Bit 63 is
shared by 9 and two entries numbered 255, placeholders: only 9 is
reported for it. Meanings are filled in as they are found.

| DP | Type | Bit | Meaning |
|---|---|---|---|
| 4 | enum | 0 | |
| 2 | value | 1 | |
| 3 | value | 2 | |
| 14 | enum | 3 | |
| 9 | enum | 63 | |
| 109 | bool | 4 | |
| 7 | bool | 5 | |
| 8 | value | 6 | |
| 13 | bitmap | 7 | |
| 108 | value | 8 | |
| 255 | value | 63 | placeholder |
| 255 | enum | 63 | placeholder |
| 127 | enum | 26 | |
| 132 | enum | 31 | |
| 110 | value | 9 | |
| 111 | value | 10 | reported as a byte × 5 |
| 112 to 116 | value | 11 to 15 | |
| 1 | bool | 16 | |
| 118 | bitmap | 17 | |
| 119, 120 | value | 18, 19 | |
| 121 | bool | 20 | |
| 122 to 126 | value | 21 to 25 | |
| 128 | raw | 27 | |
| 129 | enum | 28 | |
| 130, 131 | raw | 29, 30 | |
| 101 to 107 | raw | 32 to 38 | the weekly schedule, a day each (inferred) |

- 101 to 107: seven raw data points, reported together only with every
  other one, or one by one when set; Tuya's own valves keep a day's
  program each so. That they are the schedule, and which is which day,
  is still inferred.

## Why Get Weekly Schedule is refused

- This chip keeps the schedule, but its protocol has no command for the
  radio chip to ask a data point's value, and no answer that refuses one:
  it could not answer "unsupported command". The refusal (0x81) is the
  radio chip's, whose firmware cannot be read.
- Nor could the radio chip pass the question on: it would have to keep
  the days it has seen (after pairing, and each set), or make this chip
  report everything by sending a network status change.

## How it was read

- `mosura` (Ghidra's disassembler and decompiler, ported): `mosura -S s
  load mcu0.bin --loader raw --language ARM:LE:32:Cortex --base 0x400`,
  then `analyze` with the same options, `disasm`, `decompile`.
- Short Python scripts over the files: the OTA and GBL structure, the
  images, the strings, every Thumb `BL` decoded from the raw bytes (to
  find the callers mosura misses), the switch tables, the data point
  tables.
