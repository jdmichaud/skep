//! A thermostat's weekly schedule, as skep-protocol gives it: `schedule` asks the days, a request
//! of libskep's each since a thermostat answers a day at a time, and answers once they all ended;
//! `set_schedule` sets some days to transitions. Days by name, times as "HH:MM", setpoints in °C.
//!
//! Some thermostats, SONOFF's TRVZB among them, cannot be asked: they refuse Get Weekly Schedule,
//! and send their schedule by themselves once paired and when it is set. For a thermostat that
//! refused, skepd answers with what libskep learnt of its schedule, and asks it no more.

const std = @import("std");
const c = @import("skep_h");
const Protocol = @import("protocol.zig");
const Server = @import("Server.zig");
const methods = @import("methods.zig");
const time = @import("time.zig");

const Error = Protocol.Error;
/// The Thermostat cluster, whose endpoint a schedule is of.
const thermostat = 0x0201;
const Params = Protocol.Params;
const Stringify = std.json.Stringify;

/// The days, by their bit in the ZCL's DayOfWeekForSequence: Sunday is bit 0, the away days 7.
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

/// The ZCL status of a command a device does not have: a thermostat that cannot be asked its
/// schedule.
const unsupported_command = 0x81;

/// A day asked, and what became of it.
pub const Slot = struct {
  day: u3,
  outcome: union(enum) {
    pending,
    /// Its transitions, and when libskep learnt them, in milliseconds since 1970, if it knew.
    got: struct {
      transitions: [c.SKEP_MAX_TRANSITIONS]c.struct_skep_transition,
      count: usize,
      time: ?i64,
    },
    /// The ZCL status the thermostat refused with.
    status: u8,
    /// The error libskep ended the request with.
    failed: c_int,
  } = .pending,
};

/// The days that answer one `schedule` request of a client.
pub const Group = struct {
  client: u32,
  id: i64,
  slots: [day_names.len]Slot = undefined,
  count: usize = 0,
  /// Days not ended yet.
  left: usize = 0,
};

/// The bit of a day's name, if it is one.
fn dayOf(name: []const u8) ?u3 {
  for (day_names, 0..) |n, i| {
    if (std.mem.eql(u8, n, name)) return @intCast(i);
  }
  return null;
}

/// The days named in `value`, an array of names: every day of the week without one.
fn daysOf(p: *Protocol, value: ?std.json.Value) Error!u8 {
  const list = value orelse return 0x7f;
  var days: u8 = 0;
  for (try p.arrayOf(list, "days")) |name| {
    const text = switch (name) {
      .string => |s| s,
      else => return p.fail("EINVAL", "days: names of days", .{}),
    };
    const day = dayOf(text) orelse return p.fail("EINVAL", "days: no day {s}", .{ text });
    days |= @as(u8, 1) << day;
  }
  if (days == 0) return p.fail("EINVAL", "days: none", .{});
  return days;
}

/// The thermostat a request is for: its device, and its endpoint, the first one with the cluster
/// unless given.
fn settingOf(p: *Protocol, a: std.mem.Allocator, ps: Params) Error!c.struct_skep_setting {
  var setting = std.mem.zeroes(c.struct_skep_setting);
  setting.device = try p.deviceOf(ps.get("device"));
  setting.endpoint = if (ps.get("endpoint")) |e| switch (e) {
    .integer => |i| std.math.cast(u8, i) orelse return p.fail("EINVAL", "endpoint: 0 to 255", .{}),
    else => return p.fail("EINVAL", "endpoint: 0 to 255", .{}),
  } else for (try methods.sourcesOf(p, a, setting.device)) |source| {
    if (source.cluster == thermostat) break source.endpoint;
  } else return p.fail("ENOENT", "not a thermostat", .{});
  return setting;
}

/// "HH:MM" as minutes since midnight.
fn minuteOf(text: []const u8) ?u16 {
  if (text.len != 5 or text[2] != ':') return null;
  const hour = std.fmt.parseInt(u16, text[0..2], 10) catch return null;
  const minute = std.fmt.parseInt(u16, text[3..5], 10) catch return null;
  if (hour > 23 or minute > 59) return null;
  return hour * 60 + minute;
}

/// `set_schedule`: sets the days named to the transitions given.
pub fn set(
  p: *Protocol,
  a: std.mem.Allocator,
  client: *Server.Client,
  id: i64,
  ps: Params,
) Error!void {
  try p.params(ps, &.{ "device", "endpoint", "days", "transitions", "timeout" });
  const setting = try settingOf(p, a, ps);
  const days = try daysOf(p, ps.get("days") orelse return p.fail("EINVAL", "no days", .{}));
  const given = try p.arrayOf(
    ps.get("transitions") orelse return p.fail("EINVAL", "no transitions", .{}),
    "transitions",
  );
  if (given.len == 0 or given.len > c.SKEP_MAX_TRANSITIONS) {
    return p.fail("EINVAL", "transitions: 1 to {d}", .{ c.SKEP_MAX_TRANSITIONS });
  }
  var transitions: [c.SKEP_MAX_TRANSITIONS]c.struct_skep_transition = undefined;
  for (given, transitions[0..given.len]) |g, *t| {
    const object = try p.objectOf(g, &.{ "time", "heating_setpoint" }, "transitions");
    const at = switch (object.get("time") orelse .null) {
      .string => |s| minuteOf(s),
      else => null,
    } orelse return p.fail("EINVAL", "transitions: a time as HH:MM", .{});
    const setpoint: f64 = switch (object.get("heating_setpoint") orelse .null) {
      .integer => |i| @floatFromInt(i),
      .float => |f| f,
      else => return p.fail("EINVAL", "transitions: a heating_setpoint in °C", .{}),
    };
    t.* = std.mem.zeroes(c.struct_skep_transition);
    t.minute = at;
    t.heating_setpoint = setpoint;
  }
  const deadline = try p.deadlineOf(ps.get("timeout"));
  try p.room(client);
  var req: u32 = 0;
  const r = c.skep_set_schedule(p.ctx, &setting, days, &transitions, given.len, deadline, &req);
  if (r != 0) return p.failErrno(r);
  try p.wait(req, .{ .client = client.id, .id = id, .method = .set_schedule });
}

/// `schedule`: asks the days named, every day of the week without names.
pub fn get(
  p: *Protocol,
  a: std.mem.Allocator,
  client: *Server.Client,
  id: i64,
  ps: Params,
) Error!void {
  try p.params(ps, &.{ "device", "endpoint", "days", "timeout" });
  const setting = try settingOf(p, a, ps);
  const days = try daysOf(p, ps.get("days"));
  const deadline = try p.deadlineOf(ps.get("timeout"));
  if (p.pendingOf(client.id) + @popCount(days) > Protocol.max_pending_per_client) {
    return p.fail("ENOBUFS", "{d} requests pending", .{ Protocol.max_pending_per_client });
  }
  const group_id = p.next_group;
  p.next_group = if (p.next_group == std.math.maxInt(u32)) 1 else p.next_group + 1;
  try p.schedules.put(p.gpa, group_id, .{ .client = client.id, .id = id });
  const group = p.schedules.getPtr(group_id).?;
  for (0..day_names.len) |i| {
    const day: u3 = @intCast(i);
    if (days & (@as(u8, 1) << day) == 0) continue;
    group.slots[group.count] = .{ .day = day };
    const slot = &group.slots[group.count];
    group.count += 1;
    if (p.refusing.contains(setting.device)) {
      slot.outcome = learnt(p, setting.device, day);
      continue;
    }
    var req: u32 = 0;
    const r = c.skep_get_schedule(p.ctx, &setting, @as(u8, 1) << day, deadline, &req);
    // A model libskep knows not to answer.
    if (r == -@as(c_int, @backingInt(std.posix.E.OPNOTSUPP))) {
      slot.outcome = learnt(p, setting.device, day);
      continue;
    }
    if (r != 0) {
      slot.outcome = .{ .failed = r };
      continue;
    }
    p.pending.put(p.gpa, req, .{
      .client = client.id,
      .id = id,
      .method = .schedule,
      .device = setting.device,
      .day = day,
      .group = group_id,
    }) catch {
      _ = c.skep_cancel(p.ctx, req);
      slot.outcome = .{ .failed = -@as(c_int, @backingInt(std.posix.E.NOMEM)) };
      continue;
    };
    group.left += 1;
  }
  // None went out: the answer is now.
  if (group.left == 0) {
    finish(p, group_id);
  }
}

/// A day of a group ended: its transitions, or why it has none; and the answer once it was the
/// last.
pub fn dayEnded(p: *Protocol, pending: Protocol.Pending, e: *const c.skep_event) void {
  const group = p.schedules.getPtr(pending.group) orelse return;
  for (group.slots[0..group.count]) |*slot| {
    if (slot.day != pending.day) continue;
    const error_code = c.skep_event_get_error(e);
    const status = c.skep_event_get_status(e);
    if (error_code != 0) {
      slot.outcome = .{ .failed = error_code };
    } else if (status == unsupported_command) {
      // Out of memory: asked again next time.
      p.refusing.put(p.gpa, pending.device, {}) catch {};
      slot.outcome = learnt(p, pending.device, slot.day);
    } else if (status != 0) {
      slot.outcome = .{ .status = status };
    } else {
      slot.outcome = .{ .got = .{ .transitions = undefined, .count = 0, .time = time.now(p.io) } };
      var days: u8 = 0;
      const got = &slot.outcome.got;
      const r = c.skep_event_get_schedule(
        e,
        &days,
        &got.transitions,
        got.transitions.len,
        &got.count,
      );
      // A device that answered other than with a schedule.
      if (r != 0) {
        slot.outcome = .{ .failed = r };
      }
    }
  }
  group.left -= 1;
  if (group.left == 0) {
    finish(p, pending.group);
  }
}

/// A day of a thermostat's schedule as libskep learnt it, or refused as the thermostat refuses to
/// be asked if it did not.
fn learnt(p: *const Protocol, device: u64, day: u3) @FieldType(Slot, "outcome") {
  var got: @FieldType(@FieldType(Slot, "outcome"), "got") = undefined;
  var unix_time: i64 = 0;
  const r = c.skep_device_get_schedule(
    p.ctx,
    device,
    @as(u8, 1) << day,
    &got.transitions,
    got.transitions.len,
    &got.count,
    &unix_time,
  );
  if (r == -@as(c_int, @backingInt(std.posix.E.NOENT))) return .{ .status = unsupported_command };
  if (r != 0) return .{ .failed = r };
  got.time = if (unix_time == 0) null else unix_time * 1000;
  return .{ .got = got };
}

/// Answers the group's request, if its client is still there, and forgets the group.
fn finish(p: *Protocol, group_id: u32) void {
  const entry = p.schedules.fetchRemove(group_id) orelse return;
  const group = entry.value;
  const client = p.clientOf(group.client) orelse return;
  var m: Protocol.Message = undefined;
  m.init(p.gpa);
  defer m.deinit();
  writeResult(p, &m, &group) catch return;
  p.send(client, &m);
}

fn writeResult(p: *Protocol, m: *Protocol.Message, group: *const Group) !void {
  try p.result(m, group.id);
  try m.j.objectField("days");
  try m.j.beginArray();
  for (group.slots[0..group.count]) |slot| {
    try m.j.beginObject();
    try m.j.objectField("day");
    try m.j.write(day_names[slot.day]);
    switch (slot.outcome) {
      .got => |got| {
        try m.j.objectField("transitions");
        try m.j.beginArray();
        for (got.transitions[0..@min(got.count, got.transitions.len)]) |t| {
          try m.j.beginObject();
          try m.j.objectField("time");
          try m.j.print("\"{d:0>2}:{d:0>2}\"", .{ t.minute / 60, t.minute % 60 });
          try m.j.objectField("heating_setpoint");
          try m.j.write(t.heating_setpoint);
          try m.j.endObject();
        }
        try m.j.endArray();
        if (got.time) |t| {
          var buffer: [32]u8 = undefined;
          try m.j.objectField("time");
          try m.j.write(time.format(&buffer, t));
        }
      },
      .status => |status| {
        try m.j.objectField("status");
        try m.j.write(status);
      },
      .failed => |r| {
        var buffer: [24]u8 = undefined;
        try m.j.objectField("error");
        try m.j.write(Protocol.errnoCode(&buffer, r));
      },
      .pending => {},
    }
    try m.j.endObject();
  }
  try m.j.endArray();
}

pub fn deinit(p: *Protocol) void {
  p.schedules.deinit(p.gpa);
}

test "times of day are read as HH:MM" {
  try std.testing.expectEqual(390, minuteOf("06:30").?);
  try std.testing.expectEqual(0, minuteOf("00:00").?);
  try std.testing.expectEqual(null, minuteOf("24:00"));
  try std.testing.expectEqual(null, minuteOf("6:30"));
  try std.testing.expectEqual(6, dayOf("saturday").?);
  try std.testing.expectEqual(null, dayOf("weekday"));
}
