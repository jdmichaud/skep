//! What libskep knows of particular devices: the steps that set one up once it is interviewed,
//! binding its clusters to the coordinator and configuring their reporting.
//!
//! A device is found by the model identifier of its Basic cluster. One that is not known is
//! interviewed and needs no setup: its endpoints and clusters are known, and requests can bind
//! and configure it.
//!
//! The entries are ported from zigbee-herdsman-converters (src/devices/third_reality.ts, and the
//! reporting defaults of src/lib/modernExtend.ts, its light() among them, and src/lib/reporting.ts):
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

const std = @import("std");
const readings = @import("readings.zig");
const clock = @import("clock.zig");
const zcl = @import("zcl.zig");

pub const Step = union(enum) {
  /// Bind a cluster of an endpoint to the coordinator, so that the device sends it reports.
  bind: struct { endpoint: u8, cluster: u16 },
  /// Configure how the device reports an attribute.
  report: struct { endpoint: u8, cluster: u16, reporting: zcl.Reporting },
};

/// How the ZCL sets a cluster up, for any device with it: the cluster bound, then these
/// reports. A device that lacks one of the attributes refuses its reporting, which does not fail
/// its setup.
pub const ClusterSetup = struct {
  cluster: u16,
  reports: []const zcl.Reporting,
};

/// The ZCL's setups, as zigbee-herdsman-converters' reporting defaults (src/lib/reporting.ts) and
/// the sensor's battery below.
pub const standard_setups = [_]ClusterSetup{
  .{
    .cluster = Cluster.thermostat,
    .reports = &.{
      // LocalTemperature and OccupiedHeatingSetpoint, in hundredths of a degree: on a change of
      // 0.1 °C.
      reporting(Attribute.thermostat.local_temperature, zcl.Type.int16, 0, hour, 10),
      reporting(Attribute.thermostat.occupied_heating_setpoint, zcl.Type.int16, 0, hour, 10),
      // SystemMode and ThermostatRunningState, whenever they change; PIHeatingDemand, on a
      // change of 10 %.
      reporting(Attribute.thermostat.system_mode, zcl.Type.enum8, 10, hour, 0),
      reporting(Attribute.thermostat.running_state, zcl.Type.bitmap16, 0, hour, 0),
      reporting(Attribute.thermostat.pi_heating_demand, zcl.Type.uint8, 0, hour, 10),
    },
  },
  .{
    .cluster = Cluster.power_configuration,
    .reports = &.{
      // BatteryPercentageRemaining, in halves of a percent: on a change of 5 %.
      reporting(
        Attribute.power_configuration.battery_percentage_remaining,
        zcl.Type.uint8,
        hour,
        max_interval,
        10,
      ),
    },
  },
};

pub const Entry = struct {
  /// The model identifier the device gives in its Basic cluster.
  model: []const u8,
  /// Where it counts time from, when it reads the coordinator's: the ZCL's 2000, or 1970.
  time_epoch: clock.Epoch = .zcl,
  /// Whether a thermostat answers Get Weekly Schedule. One that does not sends its schedule by
  /// itself, once paired and when it is set.
  answers_schedule: bool = true,
  steps: []const Step,
  /// Readings whose scale is the device's, or that it gets wrong, before the standard ones.
  readings: []const readings.Definition = &.{},
};

pub const Cluster = zcl.Cluster;
const Attribute = zcl.AttributeId;

/// Seconds: the longest interval zigbee-herdsman-converters asks for.
const max_interval = 65000;
const hour = 3600;

fn report(endpoint: u8, cluster: u16, attribute: u16, t: u8, min: u16, max: u16, change: u64) Step {
  return .{
    .report = .{
      .endpoint = endpoint,
      .cluster = cluster,
      .reporting = reporting(attribute, t, min, max, change),
    },
  };
}

/// How an attribute of type `t` is reported: at most every `min` seconds, at least every `max`,
/// on a change of `change`, in its unit.
fn reporting(attribute: u16, t: u8, min: u16, max: u16, change: u64) zcl.Reporting {
  return .{
    .attribute = attribute,
    .type = t,
    .min_interval = min,
    .max_interval = max,
    .change = .unsigned(t, change),
  };
}

pub const entries = [_]Entry{
  // SONOFF TRVZB, a radiator valve: set up as the ZCL's thermostats are, with Sonoff's settings;
  // its temperature calibration spans ±12.7 °C, not the ZCL's ±2.5 °C, and it counts time from
  // 1970, as zigbee-herdsman-converters answers it (customTimeResponse("1970_UTC")). It refuses
  // Get Weekly Schedule (UNSUP_CLUSTER_COMMAND): doc/trvzb.md says why.
  .{
    .model = "TRVZB",
    .time_epoch = .unix,
    .answers_schedule = false,
    .steps = &.{},
    .readings = &.{.{
      .cluster = Cluster.thermostat,
      .attribute = Attribute.thermostat.local_temperature_calibration,
      .name = "temperature_calibration",
      .unit = "°C",
      .divisor = 10,
      .set = .{ .write = .{ .type = zcl.Type.int8, .min = -127, .max = 127 } },
    }},
  },
  // ThirdReality Temperature and Humidity Sensor Lite.
  .{
    .model = "3RTHS0224Z",
    .steps = &.{
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.temperature } },
      // MeasuredValue, in hundredths of a degree: on a change of 1 °C.
      report(1, Cluster.temperature, Attribute.measured_value, zcl.Type.int16, 10, hour, 100),
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.humidity } },
      // MeasuredValue, in hundredths of a percent: on a change of 1 %.
      report(1, Cluster.humidity, Attribute.measured_value, zcl.Type.uint16, 10, hour, 100),
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.power_configuration } },
      // BatteryPercentageRemaining, in halves of a percent: on a change of 5 %.
      report(
        1,
        Cluster.power_configuration,
        Attribute.power_configuration.battery_percentage_remaining,
        zcl.Type.uint8,
        hour,
        max_interval,
        10,
      ),
    },
  },
  // ThirdReality Smart Color Bulb ZL4, which zigbee-herdsman-converters handles as the ZL1 and
  // ZL2. It reports nothing by itself once its first state after joining is sent: its state is
  // bound and reported as light() does when asked to configure reporting, which the ZL1's
  // definition does not ask, so that changes made by other means are known too.
  .{
    .model = "3RCB02070Z",
    .steps = &.{
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.on_off } },
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.level_control } },
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.color_control } },
      // OnOff, whenever it changes.
      report(1, Cluster.on_off, Attribute.on_off.on_off, zcl.Type.boolean, 0, max_interval, 0),
      // CurrentLevel: at most every 5 s.
      report(
        1,
        Cluster.level_control,
        Attribute.level_control.current_level,
        zcl.Type.uint8,
        5,
        max_interval,
        1,
      ),
      // ColorTemperatureMireds, CurrentX, CurrentY, CurrentHue and CurrentSaturation: at most
      // every 10 s.
      report(
        1,
        Cluster.color_control,
        Attribute.color_control.color_temperature_mireds,
        zcl.Type.uint16,
        10,
        max_interval,
        1,
      ),
      report(
        1,
        Cluster.color_control,
        Attribute.color_control.current_x,
        zcl.Type.uint16,
        10,
        max_interval,
        1,
      ),
      report(
        1,
        Cluster.color_control,
        Attribute.color_control.current_y,
        zcl.Type.uint16,
        10,
        max_interval,
        1,
      ),
      report(
        1,
        Cluster.color_control,
        Attribute.color_control.current_hue,
        zcl.Type.uint8,
        10,
        max_interval,
        1,
      ),
      report(
        1,
        Cluster.color_control,
        Attribute.color_control.current_saturation,
        zcl.Type.uint8,
        10,
        max_interval,
        1,
      ),
    },
  },
  // ThirdReality Smart Plug E2.
  .{
    .model = "3RSPE01044BZ",
    .steps = &.{
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.on_off } },
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.electrical_measurement } },
      .{ .bind = .{ .endpoint = 1, .cluster = Cluster.metering } },
      // OnOff, whenever it changes.
      report(1, Cluster.on_off, Attribute.on_off.on_off, zcl.Type.boolean, 0, hour, 0),
      // ActivePower, in tenths of a watt: on a change of 1 W.
      report(
        1,
        Cluster.electrical_measurement,
        Attribute.electrical_measurement.active_power,
        zcl.Type.int16,
        5,
        hour,
        10,
      ),
      // RMSCurrent, in milliamperes: on a change of 0.05 A.
      report(
        1,
        Cluster.electrical_measurement,
        Attribute.electrical_measurement.rms_current,
        zcl.Type.uint16,
        5,
        hour,
        50,
      ),
      // RMSVoltage, in tenths of a volt: on a change of 0.5 V.
      report(
        1,
        Cluster.electrical_measurement,
        Attribute.electrical_measurement.rms_voltage,
        zcl.Type.uint16,
        5,
        hour,
        5,
      ),
    },
    // Its multipliers and divisors are not to be trusted: zigbee-herdsman-converters fixes them.
    .readings = &.{
      .{
        .cluster = Cluster.electrical_measurement,
        .attribute = Attribute.electrical_measurement.active_power,
        .name = "power",
        .unit = "W",
        .divisor = 10,
      },
      .{
        .cluster = Cluster.metering,
        .attribute = Attribute.metering.current_summation_delivered,
        .name = "energy",
        .unit = "kWh",
        .divisor = 3600000,
      },
      .{
        .cluster = Cluster.electrical_measurement,
        .attribute = Attribute.electrical_measurement.rms_voltage,
        .name = "voltage",
        .unit = "V",
        .divisor = 10,
      },
      .{
        .cluster = Cluster.electrical_measurement,
        .attribute = Attribute.electrical_measurement.rms_current,
        .name = "current",
        .unit = "A",
        .divisor = 1000,
      },
      .{
        .cluster = Cluster.electrical_measurement,
        .attribute = Attribute.electrical_measurement.power_factor,
        .name = "power_factor",
        .unit = "",
        .divisor = 100,
      },
      .{
        .cluster = Cluster.electrical_measurement,
        .attribute = Attribute.electrical_measurement.ac_frequency,
        .name = "frequency",
        .unit = "Hz",
      },
    },
  },
};

/// The entry of a device of this model, if libskep knows it.
pub fn find(model: []const u8) ?*const Entry {
  for (&entries) |*entry| {
    if (std.mem.eql(u8, entry.model, model)) return entry;
  }
  return null;
}

test "devices are found by model" {
  const sensor = find("3RTHS0224Z").?;
  try std.testing.expectEqual(6, sensor.steps.len);
  try std.testing.expectEqual(Cluster.temperature, sensor.steps[0].bind.cluster);
  try std.testing.expectEqual(null, find("3RTHS0224"));
  // Each reporting step reports a cluster an earlier step bound.
  for (entries) |entry| {
    for (entry.steps, 0..) |step, i| {
      const r = switch (step) {
        .report => |r| r,
        .bind => continue,
      };
      for (entry.steps[0..i]) |earlier| {
        if (earlier == .bind and
          earlier.bind.cluster == r.cluster and
          earlier.bind.endpoint == r.endpoint) {
          break;
        }
      } else {
        return error.TestUnboundReport;
      }
    }
  }
}
