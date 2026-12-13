//! Readings: what an attribute is in words and units, such as a temperature in °C, scaled from
//! the hundredths of a degree the ZCL reports it in. The ZCL fixes the scale of some attributes;
//! others, electrical measurements among them, are scaled by factors the device gives, which its
//! entry in devices.zig says, corrected where the device gives them wrong.
//!
//! Some readings can be set: by a command of their cluster, with the value scaled back, as a
//! light's level or colour temperature is, or by writing their attribute, as a thermostat's
//! setpoint is. Some readings are names rather than numbers, a thermostat's mode, and some are bits
//! of their attribute, whether a thermostat heats.

const std = @import("std");
const zcl = @import("zcl.zig");

/// An attribute that libskep names, and how to scale it.
pub const Definition = struct {
  cluster: u16,
  attribute: u16,
  name: [:0]const u8,
  /// Empty for none.
  unit: [:0]const u8,
  /// The value in its unit is the attribute's divided by this.
  divisor: f64 = 1,
  /// Whether the value is this divisor divided by the attribute's instead: a colour temperature
  /// in kelvins, from mireds.
  inverse: bool = false,
  /// The bits of the attribute the reading is made of: 1 while any of them is set, 0 otherwise;
  /// 0 for the whole attribute.
  mask: u64 = 0,
  /// The names of the reading's values, for one whose values are names rather than numbers: its
  /// value is then the attribute's.
  values: []const Named = &.{},
  /// How it is set, if it can be.
  set: ?Set = null,
};

/// Whether a reading is a yes or a no, 1 or 0, rather than a quantity: one made of bits of its
/// attribute, set by On and Off, or written as a ZCL boolean.
pub fn isBoolean(definition: *const Definition) bool {
  if (definition.mask != 0) return true;
  const set = definition.set orelse return false;
  return switch (set) {
    .on_off => true,
    .write => |w| w.type == zcl.Type.boolean,
    .move => false,
  };
}

/// A value of a reading whose values are names, such as a thermostat's mode.
pub const Named = struct {
  value: i64,
  name: [:0]const u8,
};

/// How a reading is set: by a command of its cluster.
pub const Set = union(enum) {
  /// On/Off's On for a value other than 0, Off for 0.
  on_off,
  /// A command whose arguments are the attribute's value, of its type and at most `max`, then a
  /// transition time in tenths of a second: Move to Level with On/Off and the like. Move to Hue
  /// has a direction between them, 0 for the shortest way round.
  move: struct {
    command: u8,
    type: u8,
    max: u64,
    direction: bool = false,
    /// The attributes of the same cluster that hold the least and the greatest value the device
    /// itself takes, if it says: a light's own colour temperatures. Its interview reads them.
    bounds: ?[2]u16 = null,
  },
  /// Write Attributes, with a value of the attribute's type: one from `min` to `max`, as the ZCL
  /// lets the attribute take, within the device's own limits if `bounds` names the attributes
  /// that hold them (a thermostat's setpoint limits); one of the names of a named reading; 1 or 0
  /// for bits, which sets them all or none.
  write: struct {
    type: u8,
    min: i64 = 0,
    max: i64 = 0,
    bounds: ?[2]u16 = null,
  },
};

/// The attributes that bound a reading's values on a device, if any.
pub fn boundsOf(definition: *const Definition) ?[2]u16 {
  const set = definition.set orelse return null;
  return switch (set) {
    .move => |m| m.bounds,
    .write => |w| w.bounds,
    .on_off => null,
  };
}

/// The values a settable reading's attribute takes, if a range says them.
fn attributeRange(set: Set) ?[2]i64 {
  return switch (set) {
    .move => |m| .{ 0, @intCast(m.max) },
    .write => |w| .{ w.min, w.max },
    .on_off => null,
  };
}

/// The device's own limits of a reading's attribute, from the values of its bounds' attributes:
/// none unless both are known and make a range the reading can take.
pub fn deviceLimits(definition: *const Definition, least: ?i64, greatest: ?i64) ?[2]i64 {
  const set = definition.set orelse return null;
  const span = attributeRange(set) orelse return null;
  const l = least orelse return null;
  const g = greatest orelse return null;
  if (l > g or l < span[0] or g > span[1]) return null;
  // A reading that is a divisor divided by the attribute has no value for 0.
  if (definition.inverse and l == 0) return null;
  return .{ l, g };
}

/// What sets a reading: a command of its cluster, or a write of its attribute.
pub const Action = union(enum) {
  command: Command,
  write: struct { attribute: u16, value: zcl.Value },
};

/// A command that sets a reading, and its arguments.
pub const Command = struct {
  id: u8,
  arguments: [3]zcl.Value = undefined,
  count: usize = 0,

  fn add(c: *Command, value: zcl.Value) void {
    c.arguments[c.count] = value;
    c.count += 1;
  }
};

/// A reading of an attribute.
pub const Reading = struct {
  name: [*:0]const u8,
  unit: [*:0]const u8,
  value: f64,
  /// A yes or a no.
  boolean: bool = false,
};

/// `struct skep_reading_source`.
pub const CSource = extern struct {
  endpoint: u8,
  cluster: u16,
  attribute: u16,
  settable: u8,
  boolean: u8 = 0,
  name: [*:0]const u8,
  unit: [*:0]const u8,
  min: f64 = 0,
  max: f64 = 0,
  reserved: [2]u64 = @splat(0),
};

/// `struct skep_reading_value`.
pub const CValue = extern struct {
  value: f64,
  name: [*:0]const u8,
  reserved: [2]u64 = @splat(0),
};

/// `struct skep_setting`.
pub const CSetting = extern struct {
  device: u64,
  endpoint: u8,
  transition: f64,
  reserved: [4]u32,
};

/// Attributes whose scale the ZCL fixes, in the order devices list them: what matters most
/// first.
pub const standard = [_]Definition{
  // On/Off: 1 for on, 0 for off.
  .{
    .cluster = zcl.Cluster.on_off,
    .attribute = zcl.AttributeId.on_off.on_off,
    .name = "on",
    .unit = "",
    .set = .on_off,
  },
  // Level Control: CurrentLevel, 0 to 254, set by Move to Level with On/Off, which switches the
  // light off at 0 and on above.
  .{
    .cluster = zcl.Cluster.level_control,
    .attribute = zcl.AttributeId.level_control.current_level,
    .name = "level",
    .unit = "%",
    .divisor = 2.54,
    .set = .{
      .move = .{
        .command = zcl.ClusterCommand.level_control.move_to_level_with_on_off,
        .type = zcl.Type.uint8,
        .max = 254,
      },
    },
  },
  // Color Control: ColorTemperatureMireds, in kelvins; CurrentHue, 0 to 254 for the whole circle;
  // CurrentSaturation, 0 to 254; CurrentX and CurrentY, the CIE 1931 chromaticity, in 65536ths.
  .{
    .cluster = zcl.Cluster.color_control,
    .attribute = zcl.AttributeId.color_control.color_temperature_mireds,
    .name = "color_temperature",
    .unit = "K",
    .divisor = 1_000_000,
    .inverse = true,
    // Move to Color Temperature, within ColorTempPhysicalMinMireds and MaxMireds.
    .set = .{
      .move = .{
        .command = zcl.ClusterCommand.color_control.move_to_color_temperature,
        .type = zcl.Type.uint16,
        .max = 0xfeff,
        .bounds = .{
          zcl.AttributeId.color_control.physical_min_mireds,
          zcl.AttributeId.color_control.physical_max_mireds,
        },
      },
    },
  },
  // Move to Hue, the shortest way round.
  .{
    .cluster = zcl.Cluster.color_control,
    .attribute = zcl.AttributeId.color_control.current_hue,
    .name = "hue",
    .unit = "°",
    .divisor = 254.0 / 360.0,
    .set = .{
      .move = .{
        .command = zcl.ClusterCommand.color_control.move_to_hue,
        .type = zcl.Type.uint8,
        .max = 254,
        .direction = true,
      },
    },
  },
  // Move to Saturation.
  .{
    .cluster = zcl.Cluster.color_control,
    .attribute = zcl.AttributeId.color_control.current_saturation,
    .name = "saturation",
    .unit = "%",
    .divisor = 2.54,
    .set = .{
      .move = .{
        .command = zcl.ClusterCommand.color_control.move_to_saturation,
        .type = zcl.Type.uint8,
        .max = 254,
      },
    },
  },
  .{
    .cluster = zcl.Cluster.color_control,
    .attribute = zcl.AttributeId.color_control.current_x,
    .name = "color_x",
    .unit = "",
    .divisor = 65536,
  },
  .{
    .cluster = zcl.Cluster.color_control,
    .attribute = zcl.AttributeId.color_control.current_y,
    .name = "color_y",
    .unit = "",
    .divisor = 65536,
  },
  // Thermostat: LocalTemperature, in hundredths of a degree.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.local_temperature,
    .name = "temperature",
    .unit = "°C",
    .divisor = 100,
  },
  // OccupiedHeatingSetpoint, in hundredths of a degree: written, within the thermostat's
  // MinHeatSetpointLimit and MaxHeatSetpointLimit, of the -273.15 to 327.67 °C the ZCL allows.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.occupied_heating_setpoint,
    .name = "heating_setpoint",
    .unit = "°C",
    .divisor = 100,
    .set = .{
      .write = .{
        .type = zcl.Type.int16,
        .min = -27315,
        .max = 32767,
        .bounds = .{
          zcl.AttributeId.thermostat.min_heat_setpoint_limit,
          zcl.AttributeId.thermostat.max_heat_setpoint_limit,
        },
      },
    },
  },
  // SystemMode, written.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.system_mode,
    .name = "mode",
    .unit = "",
    .values = &.{
      .{ .value = 0x00, .name = "off" },
      // Following the thermostat's weekly schedule.
      .{ .value = 0x01, .name = "auto" },
      .{ .value = 0x03, .name = "cool" },
      .{ .value = 0x04, .name = "heat" },
      .{ .value = 0x05, .name = "emergency_heat" },
      .{ .value = 0x06, .name = "precooling" },
      .{ .value = 0x07, .name = "fan_only" },
      .{ .value = 0x08, .name = "dry" },
      .{ .value = 0x09, .name = "sleep" },
    },
    .set = .{ .write = .{ .type = zcl.Type.enum8 } },
  },
  // ThermostatRunningState: Heat State On, or Heat 2nd Stage State On.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.running_state,
    .name = "heating",
    .unit = "",
    .mask = 0x0009,
  },
  // PIHeatingDemand: how far open a valve is, or how hard a heater heats.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.pi_heating_demand,
    .name = "heating_demand",
    .unit = "%",
  },
  // LocalTemperatureCalibration, in tenths of a degree: written, ±2.5 °C as the ZCL says.
  .{
    .cluster = zcl.Cluster.thermostat,
    .attribute = zcl.AttributeId.thermostat.local_temperature_calibration,
    .name = "temperature_calibration",
    .unit = "°C",
    .divisor = 10,
    .set = .{ .write = .{ .type = zcl.Type.int8, .min = -25, .max = 25 } },
  },
  // Temperature Measurement: hundredths of a degree.
  .{
    .cluster = zcl.Cluster.temperature,
    .attribute = zcl.AttributeId.measured_value,
    .name = "temperature",
    .unit = "°C",
    .divisor = 100,
  },
  // Relative Humidity Measurement: hundredths of a percent.
  .{
    .cluster = zcl.Cluster.humidity,
    .attribute = zcl.AttributeId.measured_value,
    .name = "humidity",
    .unit = "%",
    .divisor = 100,
  },
  // Pressure Measurement: tenths of a kilopascal, which are hectopascals.
  .{
    .cluster = zcl.Cluster.pressure,
    .attribute = zcl.AttributeId.measured_value,
    .name = "pressure",
    .unit = "hPa",
  },
  // Power Configuration: BatteryPercentageRemaining in halves of a percent, BatteryVoltage in
  // tenths of a volt.
  .{
    .cluster = zcl.Cluster.power_configuration,
    .attribute = zcl.AttributeId.power_configuration.battery_percentage_remaining,
    .name = "battery",
    .unit = "%",
    .divisor = 2,
  },
  .{
    .cluster = zcl.Cluster.power_configuration,
    .attribute = zcl.AttributeId.power_configuration.battery_voltage,
    .name = "battery_voltage",
    .unit = "V",
    .divisor = 10,
  },
};

/// The ZCL's definition of an attribute's reading, if it has one: a device's profile says which
/// definition it takes.
pub fn standardOf(cluster: u16, attribute: u16) ?*const Definition {
  for (&standard) |*d| {
    if (d.cluster == cluster and d.attribute == attribute) return d;
  }
  return null;
}

/// The reading of a value, or null if it has none: of a type that is not a number, or the value
/// the ZCL reserves for "invalid", such as 0x8000 for a 16-bit signed measurement.
pub fn read(definition: *const Definition, value: zcl.Value) ?Reading {
  const kind = zcl.kindOf(value.type) orelse return null;
  if (definition.mask != 0) {
    if (kind != .unsigned) return null;
    return .{
      .name = definition.name.ptr,
      .unit = definition.unit.ptr,
      .value = if (value.v.u & definition.mask != 0) 1 else 0,
      .boolean = true,
    };
  }
  const raw: f64 = switch (kind) {
    .unsigned => |size| blk: {
      // All ones: invalid, except for booleans and bitmaps, which have no invalid value.
      if (value.type != zcl.Type.boolean and
        !isBitmap(value.type) and
        size < 8 and
        value.v.u == (@as(u64, 1) << @intCast(@as(u7, size) * 8)) - 1) {
        return null;
      }
      break :blk @floatFromInt(value.v.u);
    },
    .signed => |size| blk: {
      // The lowest value: invalid.
      if (size < 8 and value.v.i == -(@as(i64, 1) << @intCast(@as(u7, size) * 8 - 1))) return null;
      break :blk @floatFromInt(value.v.i);
    },
    .float => if (std.math.isFinite(value.v.f)) value.v.f else return null,
    else => return null,
  };
  if (definition.inverse and raw == 0) return null;
  return .{
    .name = definition.name.ptr,
    .unit = definition.unit.ptr,
    .value = if (definition.inverse) definition.divisor / raw else raw / definition.divisor,
    .boolean = isBoolean(definition),
  };
}

/// Whether `t` is one of the bitmaps, 8 to 64 bits.
fn isBitmap(t: u8) bool {
  return t >= zcl.Type.bitmap8 and t <= zcl.Type.bitmap8 + 7;
}

/// The name of a named reading's value, if it is one of its names.
pub fn nameOf(definition: *const Definition, value: f64) ?[:0]const u8 {
  for (definition.values) |v| {
    if (@as(f64, @floatFromInt(v.value)) == value) return v.name;
  }
  return null;
}

/// The longest transition a setting takes, in seconds: 0xfffe tenths, SKEP_MAX_TRANSITION.
pub const max_transition = 6553.4;

/// Why a setting cannot be made: a value out of the reading's range, or a value, transition or
/// reading that is not one at all.
pub const SettingError = error{ OutOfRange, Invalid };

/// The values a settable reading takes, in its unit, within `limits` of the attribute's own if the
/// device has some, such as a light's range of colour temperatures.
pub fn range(definition: *const Definition, limits: ?[2]i64) [2]f64 {
  const set = definition.set orelse return .{ 0, 0 };
  if (set == .on_off or definition.mask != 0) return .{ 0, 1 };
  if (definition.values.len > 0) {
    var least: i64 = std.math.maxInt(i64);
    var greatest: i64 = std.math.minInt(i64);
    for (definition.values) |v| {
      least = @min(least, v.value);
      greatest = @max(greatest, v.value);
    }
    return .{ @floatFromInt(least), @floatFromInt(greatest) };
  }
  const span = attributeRange(set).?;
  const raw: [2]f64 = if (limits) |l|
    .{ @floatFromInt(l[0]), @floatFromInt(l[1]) }
  else
    .{ if (definition.inverse) 1 else @floatFromInt(span[0]), @floatFromInt(span[1]) };
  if (definition.inverse) return .{ definition.divisor / raw[1], definition.divisor / raw[0] };
  return .{ raw[0] / definition.divisor, raw[1] / definition.divisor };
}

/// What sets a reading to a value in its unit, over a transition in seconds where it takes one,
/// within `limits` of the attribute's own if the device has some.
pub fn setting(
  definition: *const Definition,
  value: f64,
  transition: f64,
  limits: ?[2]i64,
) SettingError!Action {
  const set = definition.set orelse return error.Invalid;
  if (!std.math.isFinite(value)) return error.Invalid;
  switch (set) {
    .on_off => return .{
      .command = .{
        .id = if (value != 0) zcl.ClusterCommand.on_off.on else zcl.ClusterCommand.on_off.off,
      },
    },
    .write => |w| {
      // A write takes no time: a transition is only checked, as for any setting.
      _ = try transitionOf(transition);
      const raw: i64 = if (definition.values.len > 0) for (definition.values) |v| {
        if (@as(f64, @floatFromInt(v.value)) == value) break v.value;
      } else return error.OutOfRange else if (definition.mask != 0) blk: {
        if (value != 0 and value != 1) return error.OutOfRange;
        break :blk if (value == 1) @intCast(definition.mask) else 0;
      } else blk: {
        const l = limits orelse [2]i64{ w.min, w.max };
        const r = @round(value * definition.divisor);
        if (!(r >= @as(f64, @floatFromInt(l[0])) and r <= @as(f64, @floatFromInt(l[1])))) {
          return error.OutOfRange;
        }
        break :blk @intFromFloat(r);
      };
      const v: zcl.Value = switch (zcl.kindOf(w.type).?) {
        .signed => .signed(w.type, raw),
        else => .unsigned(w.type, @intCast(raw)),
      };
      return .{ .write = .{ .attribute = definition.attribute, .value = v } };
    },
    .move => |m| {
      const tenths = try transitionOf(transition);
      if (definition.inverse and value <= 0) return error.OutOfRange;
      const raw = @round(
        if (definition.inverse) definition.divisor / value else value * definition.divisor,
      );
      if (!(raw >= 0 and raw <= @as(f64, @floatFromInt(m.max)))) return error.OutOfRange;
      if (limits) |l| {
        if (raw < @as(f64, @floatFromInt(l[0])) or raw > @as(f64, @floatFromInt(l[1]))) {
          return error.OutOfRange;
        }
      }
      var c: Command = .{ .id = m.command };
      c.add(.unsigned(m.type, @intFromFloat(raw)));
      if (m.direction) {
        c.add(.unsigned(zcl.Type.enum8, 0));
      }
      c.add(.unsigned(zcl.Type.uint16, tenths));
      return .{ .command = c };
    },
  }
}

/// The command that sets a light's colour, an sRGB colour as 0xRRGGBB, over a transition in
/// seconds: Color Control's Move to Color, with the colour's CIE 1931 chromaticity. Its brightness
/// is left to the level; black has none, and is invalid.
pub fn colorSetting(rgb: u32, transition: f64) SettingError!Command {
  if (rgb > 0xffffff) return error.Invalid;
  const tenths = try transitionOf(transition);
  // sRGB to linear light, then to CIE 1931 XYZ (IEC 61966-2-1).
  var linear: [3]f64 = undefined;
  for (&linear, [_]u5{ 16, 8, 0 }) |*l, shift| {
    const v = @as(f64, @floatFromInt((rgb >> shift) & 0xff)) / 255;
    l.* = if (v <= 0.04045) v / 12.92 else std.math.pow(f64, (v + 0.055) / 1.055, 2.4);
  }
  const r, const g, const b = linear;
  const x = 0.4124 * r + 0.3576 * g + 0.1805 * b;
  const y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  const z = 0.0193 * r + 0.1192 * g + 0.9505 * b;
  const sum = x + y + z;
  if (sum == 0) return error.Invalid;
  var c: Command = .{ .id = zcl.ClusterCommand.color_control.move_to_color };
  for ([_]f64{ x / sum, y / sum }) |coordinate| {
    c.add(.unsigned(zcl.Type.uint16, @intFromFloat(@min(@round(coordinate * 65536), 0xfeff))));
  }
  c.add(.unsigned(zcl.Type.uint16, tenths));
  return c;
}

/// A transition in seconds, in the tenths of a second commands take; null if it does not fit.
fn transitionOf(seconds: f64) SettingError!u64 {
  if (!(seconds >= 0 and seconds <= max_transition)) return error.Invalid;
  return @intFromFloat(@round(seconds * 10));
}

const testing = std.testing;

test "readings are scaled as the ZCL or the device says" {
  const temperature = standardOf(0x0402, 0x0000).?;
  try testing.expectEqual(21.54, read(temperature, .signed(zcl.Type.int16, 2154)).?.value);
  try testing.expectEqualStrings(
    "°C",
    std.mem.span(read(temperature, .signed(zcl.Type.int16, 2154)).?.unit),
  );
  // 0x8000: invalid.
  try testing.expectEqual(null, read(temperature, .signed(zcl.Type.int16, -0x8000)));
  const battery = standardOf(0x0001, 0x0021).?;
  try testing.expectEqual(100, read(battery, .unsigned(zcl.Type.uint8, 200)).?.value);
  try testing.expectEqual(null, read(battery, .unsigned(zcl.Type.uint8, 0xff)));
  // Mireds, in kelvins.
  const color_temperature = standardOf(0x0300, 0x0007).?;
  try testing.expectEqual(4000, read(color_temperature, .unsigned(zcl.Type.uint16, 250)).?.value);
  try testing.expectEqual(null, read(color_temperature, .unsigned(zcl.Type.uint16, 0)));
  const hue = standardOf(0x0300, 0x0000).?;
  try testing.expectApproxEqAbs(180, read(hue, .unsigned(zcl.Type.uint8, 127)).?.value, 1e-9);
  const on = standardOf(0x0006, 0x0000).?;
  try testing.expectEqual(1, read(on, .unsigned(zcl.Type.boolean, 1)).?.value);
  // A device's own scale: the ZCL fixes none.
  const power: Definition = .{
    .cluster = 0x0b04,
    .attribute = 0x050b,
    .name = "power",
    .unit = "W",
    .divisor = 10,
  };
  try testing.expectEqual(11.2, read(&power, .signed(zcl.Type.int16, 112)).?.value);
  try testing.expectEqual(null, standardOf(0x0b04, 0x050b));
}

fn expectArguments(command: Command, id: u8, arguments: []const u64) !void {
  try testing.expectEqual(id, command.id);
  try testing.expectEqual(arguments.len, command.count);
  for (arguments, command.arguments[0..command.count]) |expected, actual| {
    try testing.expectEqual(expected, actual.v.u);
  }
}

test "readings are set by their clusters' commands, scaled back" {
  const level = standardOf(0x0008, 0x0000).?;
  // 50 %, over 1 s: Move to Level with On/Off.
  try expectArguments((try setting(level, 50, 1, null)).command, 0x04, &.{ 127, 10 });
  try testing.expectError(error.OutOfRange, setting(level, 101, 0, null));
  try testing.expectError(error.OutOfRange, setting(level, -1, 0, null));
  try testing.expectError(error.Invalid, setting(level, 50, -1, null));
  try testing.expectError(error.Invalid, setting(level, std.math.nan(f64), 0, null));
  // 2700 K: 370 mireds.
  try expectArguments(
    (try setting(standardOf(0x0300, 0x0007).?, 2700, 0, null)).command,
    0x0a,
    &.{ 370, 0 },
  );
  try testing.expectError(error.OutOfRange, setting(standardOf(0x0300, 0x0007).?, 0, 0, null));
  // 180°, the shortest way round.
  try expectArguments(
    (try setting(standardOf(0x0300, 0x0000).?, 180, 0, null)).command,
    0x00,
    &.{ 127, 0, 0 },
  );
  const on = standardOf(0x0006, 0x0000).?;
  try expectArguments((try setting(on, 1, 0, null)).command, 0x01, &.{});
  try expectArguments((try setting(on, 0, 0, null)).command, 0x00, &.{});
  // A light's own range: 142 to 454 mireds, 2203 to 7042 K.
  const color_temperature = standardOf(0x0300, 0x0007).?;
  try testing.expectError(error.OutOfRange, setting(color_temperature, 1000, 0, .{ 142, 454 }));
  try expectArguments(
    (try setting(color_temperature, 2700, 0, .{ 142, 454 })).command,
    0x0a,
    &.{ 370, 0 },
  );
  const kelvins = range(color_temperature, .{ 142, 454 });
  try testing.expectApproxEqAbs(2202.6, kelvins[0], 0.1);
  try testing.expectApproxEqAbs(7042.3, kelvins[1], 0.1);
  try testing.expectEqual(.{ 0, 100 }, range(level, null));
  // Not settable.
  try testing.expectError(error.Invalid, setting(standardOf(0x0402, 0x0000).?, 20, 0, null));
}

test "colours are set by their chromaticity" {
  // sRGB's red primary, and its white point, D65.
  try expectArguments(try colorSetting(0xff0000, 0.5), 0x07, &.{ 0xa3dc, 0x5479, 5 });
  try expectArguments(try colorSetting(0xffffff, 0), 0x07, &.{ 0x500e, 0x5439, 0 });
  // Brightness is the level's: a darker orange has the same chromaticity.
  try expectArguments(try colorSetting(0xff8000, 0), 0x07, &.{ 0x8b03, 0x6833, 0 });
  try testing.expectError(error.Invalid, colorSetting(0x000000, 0));
  try testing.expectError(error.Invalid, colorSetting(0x1000000, 0));
}

test "a reading's limits are a device's bounds when they make a range" {
  const temperature = standardOf(
    zcl.Cluster.color_control,
    zcl.AttributeId.color_control.color_temperature_mireds,
  ).?;
  try testing.expectEqual(
    [2]u16{
      zcl.AttributeId.color_control.physical_min_mireds,
      zcl.AttributeId.color_control.physical_max_mireds,
    },
    boundsOf(temperature).?,
  );
  try testing.expectEqual([2]i64{ 142, 454 }, deviceLimits(temperature, 142, 454).?);
  try testing.expectEqual(null, deviceLimits(temperature, 142, null));
  try testing.expectEqual(null, deviceLimits(temperature, 454, 142));
  // 0 mireds is no temperature; above the attribute's greatest is none either.
  try testing.expectEqual(null, deviceLimits(temperature, 0, 454));
  try testing.expectEqual(null, deviceLimits(temperature, 142, 0xffff));
  const level = standardOf(zcl.Cluster.level_control, 0x0000).?;
  try testing.expectEqual(null, boundsOf(level));
}

test "named readings, bits, and readings set by writing their attribute" {
  // A setpoint in hundredths of a degree, within the device's limits if it has some.
  const setpoint: Definition = .{
    .cluster = 0x0201,
    .attribute = 0x0012,
    .name = "heating_setpoint",
    .unit = "°C",
    .divisor = 100,
    .set = .{
      .write = .{
        .type = zcl.Type.int16,
        .min = -27315,
        .max = 32767,
        .bounds = .{ 0x0015, 0x0016 },
      },
    },
  };
  const written = (try setting(&setpoint, 19.5, 0, null)).write;
  try testing.expectEqual(0x0012, written.attribute);
  try testing.expectEqual(zcl.Type.int16, written.value.type);
  try testing.expectEqual(1950, written.value.v.i);
  try testing.expectEqual(-500, (try setting(&setpoint, -5, 0, null)).write.value.v.i);
  try testing.expectError(error.OutOfRange, setting(&setpoint, 3, 0, .{ 400, 3500 }));
  try testing.expectError(error.Invalid, setting(&setpoint, 20, -1, null));
  try testing.expectEqual(.{ 4, 35 }, range(&setpoint, .{ 400, 3500 }));
  try testing.expectEqual([2]i64{ -100, 3500 }, deviceLimits(&setpoint, -100, 3500).?);
  try testing.expectEqual(null, deviceLimits(&setpoint, -30000, 3500));

  // A mode, by its names' values only.
  const mode: Definition = .{
    .cluster = 0x0201,
    .attribute = 0x001c,
    .name = "mode",
    .unit = "",
    .values = &.{
      .{ .value = 0, .name = "off" },
      .{ .value = 1, .name = "auto" },
      .{ .value = 4, .name = "heat" },
    },
    .set = .{ .write = .{ .type = zcl.Type.enum8 } },
  };
  try testing.expectEqual(4, read(&mode, .unsigned(zcl.Type.enum8, 4)).?.value);
  try testing.expectEqualStrings("heat", nameOf(&mode, 4).?);
  try testing.expectEqual(null, nameOf(&mode, 2));
  try testing.expectEqual(1, (try setting(&mode, 1, 0, null)).write.value.v.u);
  try testing.expectError(error.OutOfRange, setting(&mode, 2, 0, null));
  try testing.expectEqual(.{ 0, 4 }, range(&mode, null));

  // Bits of a bitmap: 1 while any is set; set all or none.
  const heating: Definition = .{
    .cluster = 0x0201,
    .attribute = 0x0029,
    .name = "heating",
    .unit = "",
    .mask = 0x0009,
  };
  try testing.expectEqual(1, read(&heating, .unsigned(zcl.Type.bitmap16, 0x0008)).?.value);
  try testing.expectEqual(0, read(&heating, .unsigned(zcl.Type.bitmap16, 0x0002)).?.value);
  // A bitmap has no invalid value.
  try testing.expectEqual(1, read(&heating, .unsigned(zcl.Type.bitmap16, 0xffff)).?.value);
  const control: Definition = .{
    .cluster = 0xfc11,
    .attribute = 0x6017,
    .name = "smart_temperature_control",
    .unit = "",
    .mask = 0x02,
    .set = .{ .write = .{ .type = zcl.Type.bitmap8 } },
  };
  try testing.expectEqual(0x02, (try setting(&control, 1, 0, null)).write.value.v.u);
  try testing.expectEqual(0, (try setting(&control, 0, 0, null)).write.value.v.u);
  try testing.expectError(error.OutOfRange, setting(&control, 0.5, 0, null));
  try testing.expectEqual(.{ 0, 1 }, range(&control, null));
}
