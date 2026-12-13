//! Sonoff's cluster 0xFC11, which its radiator valves have: settings of their own, besides the
//! Thermostat cluster's. Its attributes are ported from zigbee-herdsman-converters
//! (src/devices/sonoff.ts, the TRVZB's custom cluster and what it exposes of it):
//!
//!   MIT License
//!
//!   Copyright (c) 2018 Koen Kanters
//!
//!   Permission is hereby granted, free of charge, to any person obtaining a copy of this
//!   software and associated documentation files (the "Software"), to deal in the Software
//!   without restriction, including without limitation the rights to use, copy, modify, merge,
//!   publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
//!   to whom the Software is furnished to do so, subject to the following conditions:
//!
//!   The above copyright notice and this permission notice shall be included in all copies or
//!   substantial portions of the Software.
//!
//!   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
//!   INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
//!   PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
//!   FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
//!   OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//!   DEALINGS IN THE SOFTWARE.

const readings = @import("../readings.zig");
const zcl = @import("../zcl.zig");

/// The manufacturer code its devices give in their node descriptors.
pub const manufacturer_code = 0x1286;
pub const cluster = 0xfc11;

/// A setting in hundredths of a degree, from `min` to `max` °C.
fn degrees(attribute: u16, name: [:0]const u8, min: i64, max: i64) readings.Definition {
  return .{
    .cluster = cluster,
    .attribute = attribute,
    .name = name,
    .unit = "°C",
    .divisor = 100,
    .set = .{ .write = .{ .type = zcl.Type.int16, .min = min * 100, .max = max * 100 } },
  };
}

/// A setting that is on or off.
fn flag(attribute: u16, name: [:0]const u8) readings.Definition {
  return .{
    .cluster = cluster,
    .attribute = attribute,
    .name = name,
    .unit = "",
    .set = .{ .write = .{ .type = zcl.Type.boolean, .min = 0, .max = 1 } },
  };
}

/// What the valve's motor measured of itself, read only.
fn motor(attribute: u16, name: [:0]const u8, unit: [:0]const u8) readings.Definition {
  return .{ .cluster = cluster, .attribute = attribute, .name = name, .unit = unit };
}

/// Its readings, what matters most first.
pub const definitions = [_]readings.Definition{
  // Which temperature the valve regulates on: its own, or one given in external_temperature;
  // external_offline when that one has not come for a while.
  .{
    .cluster = cluster,
    .attribute = 0x600e,
    .name = "temperature_sensor",
    .unit = "",
    .values = &.{
      .{ .value = 0, .name = "internal" },
      .{ .value = 1, .name = "external" },
      .{ .value = 2, .name = "external_offline" },
    },
    .set = .{ .write = .{ .type = zcl.Type.uint8 } },
  },
  // The temperature of another sensor, to regulate on: 0 to 99.9 °C.
  .{
    .cluster = cluster,
    .attribute = 0x600d,
    .name = "external_temperature",
    .unit = "°C",
    .divisor = 100,
    .set = .{ .write = .{ .type = zcl.Type.int16, .min = 0, .max = 9990 } },
  },
  // Heating stops when the temperature drops by more than 1.5 °C in 4.5 minutes.
  flag(0x6000, "open_window"),
  // The valve's buttons, locked.
  flag(0x0000, "child_lock"),
  // The temperature the valve keeps when its mode is off, so that pipes do not freeze.
  degrees(0x6002, "frost_protection", 4, 35),
  // How far the valve opens when it heats, and how far it closes when it does not, in %.
  .{
    .cluster = cluster,
    .attribute = 0x600b,
    .name = "valve_opening_degree",
    .unit = "%",
    .set = .{ .write = .{ .type = zcl.Type.uint8, .min = 0, .max = 100 } },
  },
  .{
    .cluster = cluster,
    .attribute = 0x600c,
    .name = "valve_closing_degree",
    .unit = "%",
    .set = .{ .write = .{ .type = zcl.Type.uint8, .min = 0, .max = 100 } },
  },
  // How far below the setpoint the valve opens again: -1 to -0.2 °C.
  .{
    .cluster = cluster,
    .attribute = 0x6011,
    .name = "temperature_accuracy",
    .unit = "°C",
    .divisor = 100,
    .set = .{ .write = .{ .type = zcl.Type.int16, .min = -100, .max = -20 } },
  },
  // Its own PID control of the valve, in place of the opening degree and the accuracy: bit 1.
  .{
    .cluster = cluster,
    .attribute = 0x6017,
    .name = "smart_temperature_control",
    .unit = "",
    .mask = 0x02,
    .set = .{ .write = .{ .type = zcl.Type.bitmap8 } },
  },
  // A while at another temperature: boost, the hottest for up to 3 hours, or timer, the
  // temperature given for up to a day; then back to the mode it was in.
  .{
    .cluster = cluster,
    .attribute = 0x6014,
    .name = "temporary_mode",
    .unit = "",
    .values = &.{.{ .value = 0, .name = "boost" }, .{ .value = 1, .name = "timer" }},
    .set = .{ .write = .{ .type = zcl.Type.uint8 } },
  },
  // In seconds, as minutes: up to a day.
  .{
    .cluster = cluster,
    .attribute = 0x6015,
    .name = "temporary_mode_duration",
    .unit = "min",
    .divisor = 60,
    .set = .{ .write = .{ .type = zcl.Type.uint32, .min = 0, .max = 1440 * 60 } },
  },
  degrees(0x6016, "temporary_mode_temperature", 4, 35),
  motor(0x6003, "idle_steps", ""),
  motor(0x6004, "closing_steps", ""),
  motor(0x6005, "valve_opening_limit_voltage", "mV"),
  motor(0x6006, "valve_closing_limit_voltage", "mV"),
  motor(0x6007, "valve_motor_running_voltage", "mV"),
};

test "Sonoff's switches are yes or no, its quantities are not" {
  const std = @import("std");
  var booleans: usize = 0;
  for (&definitions) |*d| {
    const yes_no = readings.isBoolean(d);
    const expected = for ([_][]const u8{
      "open_window",
      "child_lock",
      "smart_temperature_control",
    }) |name| {
      if (std.mem.eql(u8, d.name, name)) break true;
    } else false;
    try std.testing.expectEqual(expected, yes_no);
    booleans += @intFromBool(yes_no);
  }
  try std.testing.expectEqual(3, booleans);
}
