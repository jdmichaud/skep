//! A thermostat's weekly schedule, as the Thermostat cluster's commands carry it: for some days of
//! the week, the times of day at which its heating setpoint changes, and to what. Heating only:
//! the cooling setpoints a response may carry are skipped.

const std = @import("std");

const Io = std.Io;

/// The most transitions a day takes, as the ZCL's commands carry them.
pub const max_transitions = 10;

/// The days, by their bit in the ZCL's DayOfWeekForSequence, as the state names them.
pub const day_names = [_][]const u8{
  "sunday",
  "monday",
  "tuesday",
  "wednesday",
  "thursday",
  "friday",
  "saturday",
  "away",
};

/// A change of the heating setpoint, at a time of day.
pub const Transition = struct {
  /// Since midnight, 0 to 1439.
  minute: u16,
  /// °C.
  heating_setpoint: f64,
};

/// The days of a response, as the ZCL's DayOfWeekForSequence: bit 0 Sunday to bit 6 Saturday,
/// bit 7 the away days; and their transitions.
pub const Day = struct {
  days: u8,
  transitions: [max_transitions]Transition = undefined,
  count: usize = 0,
};

/// The bits of a sequence's mode.
const heat = 0x01;
const cool = 0x02;

pub const Error = error{ Invalid } || Io.Writer.Error;

/// Set Weekly Schedule's payload: `days` heated as `transitions` say, in the hundredths of a
/// degree the ZCL counts in.
pub fn writeSet(w: *Io.Writer, days: u8, transitions: []const Transition) Error!void {
  if (days == 0 or transitions.len == 0 or transitions.len > max_transitions) return error.Invalid;
  try w.writeAll(&.{ @intCast(transitions.len), days, heat });
  for (transitions) |t| {
    if (t.minute >= 24 * 60) return error.Invalid;
    const raw = @round(t.heating_setpoint * 100);
    if (!(raw >= -27315 and raw <= 32767)) return error.Invalid;
    try w.writeInt(u16, t.minute, .little);
    try w.writeInt(i16, @intFromFloat(raw), .little);
  }
}

/// Get Weekly Schedule's payload: the heating of the days `days`.
pub fn writeGet(w: *Io.Writer, days: u8) Io.Writer.Error!void {
  try w.writeAll(&.{ days, heat });
}

/// A Get Weekly Schedule Response: its days and their heating transitions, none for a sequence
/// that only cools.
pub fn parse(payload: []const u8) error{ Invalid }!Day {
  if (payload.len < 3) return error.Invalid;
  const count = payload[0];
  const mode = payload[2];
  if (count > max_transitions) return error.Invalid;
  const size: usize = 2 +
    @as(usize, if (mode & heat != 0) 2 else 0) +
    @as(usize, if (mode & cool != 0) 2 else 0);
  if (payload.len < 3 + count * size) return error.Invalid;
  var day: Day = .{ .days = payload[1] };
  if (mode & heat == 0) return day;
  for (0..count) |i| {
    const t = payload[3 + i * size..];
    day.transitions[i] = .{
      .minute = std.mem.readInt(u16, t[0..2], .little),
      .heating_setpoint = @as(f64, @floatFromInt(std.mem.readInt(i16, t[2..4], .little))) / 100,
    };
  }
  day.count = count;
  return day;
}

const testing = std.testing;

fn hex(comptime text: []const u8) [text.len / 2]u8 {
  var out: [text.len / 2]u8 = undefined;
  _ = std.fmt.hexToBytes(&out, text) catch unreachable;
  return out;
}

test "a day's schedule, as the TRVZB sent it, is read" {
  // Monday: 16 °C from 00:00, 19 °C from 07:00, ..., 16 °C from 23:00.
  const day = try parse(&hex("06020100004006a4016c075802400658024006fc036c0764054006"));
  try testing.expectEqual(0x02, day.days);
  try testing.expectEqual(6, day.count);
  try testing.expectEqual(Transition{ .minute = 0, .heating_setpoint = 16 }, day.transitions[0]);
  try testing.expectEqual(
    Transition{ .minute = 7 * 60, .heating_setpoint = 19 },
    day.transitions[1],
  );
  try testing.expectEqual(
    Transition{ .minute = 23 * 60, .heating_setpoint = 16 },
    day.transitions[5],
  );
  // Cooling setpoints skipped; a sequence that only cools has no heating.
  const both = try parse(&hex("0102030000a406d007"));
  try testing.expectEqual(Transition{ .minute = 0, .heating_setpoint = 17 }, both.transitions[0]);
  try testing.expectEqual(0, (try parse(&hex("01020200000a00"))).count);
  try testing.expectError(error.Invalid, parse(&hex("060201")));
  try testing.expectError(error.Invalid, parse(&hex("0b0201")));
}

test "a schedule is written as Set Weekly Schedule carries it" {
  var buffer: [64]u8 = undefined;
  var w: Io.Writer = .fixed(&buffer);
  try writeSet(
    &w,
    0x3e,
    &.{
      .{ .minute = 0, .heating_setpoint = 16 },
      .{ .minute = 6 * 60 + 30, .heating_setpoint = 19.5 },
    },
  );
  try testing.expectEqualSlices(u8, &hex("023e010000400686019e07"), w.buffered());
  w = .fixed(&buffer);
  try testing.expectError(
    error.Invalid,
    writeSet(&w, 0, &.{.{ .minute = 0, .heating_setpoint = 16 }}),
  );
  try testing.expectError(error.Invalid, writeSet(&w, 1, &.{}));
  try testing.expectError(
    error.Invalid,
    writeSet(&w, 1, &.{.{ .minute = 1440, .heating_setpoint = 16 }}),
  );
  try testing.expectError(
    error.Invalid,
    writeSet(&w, 1, &.{.{ .minute = 0, .heating_setpoint = 400 }}),
  );
  w = .fixed(&buffer);
  try writeGet(&w, 0x40);
  try testing.expectEqualSlices(u8, &.{ 0x40, 0x01 }, w.buffered());
}

test "fuzz: a schedule from a device is parsed safely, and written back the same" {
  try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
  var input: [80]u8 = undefined;
  const len = smith.slice(&input);
  const day = parse(input[0..len]) catch return;
  try testing.expect(day.count <= max_transitions);
  // A heating schedule read is written as it was, when it is one Set Weekly Schedule takes.
  if (day.count == 0 or day.days == 0 or input[2] != heat) return;
  var buffer: [3 + 4 * max_transitions]u8 = undefined;
  var w: Io.Writer = .fixed(&buffer);
  writeSet(&w, day.days, day.transitions[0..day.count]) catch |e| switch (e) {
    // A time past 23:59, which a device may send.
    error.Invalid => return,
    else => return e,
  };
  try testing.expectEqualSlices(u8, input[0..3 + 4 * day.count], w.buffered());
}
