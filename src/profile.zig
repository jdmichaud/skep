//! A device's profile: what libskep knows of it, as design.md's "Device knowledge" says: from the
//! ZCL for every device that has a cluster, from its vendor for every device compatible with it,
//! and from its model's entry, from the most general to the most particular, which comes first.
//! The rest of libskep asks the profile, and does not know where what it says comes from.

const std = @import("std");
const State = @import("State.zig");
const devices = @import("devices.zig");
const readings = @import("readings.zig");
const vendors = @import("vendors.zig");

const Profile = @This();

/// The model's entry; one without steps nor readings for a model libskep does not know.
model: *const devices.Entry,
/// The readings of the vendor the device is compatible with, if any.
vendor: []const readings.Definition = &.{},

const unknown: devices.Entry = .{ .model = "", .steps = &.{} };

pub fn of(d: *const State.Device) Profile {
  const vendor = if (vendors.of(d)) |v| v.readings else &.{};
  const model = d.model orelse return .{ .model = &unknown, .vendor = vendor };
  return .{ .model = devices.find(model) orelse &unknown, .vendor = vendor };
}

/// The tables of readings, from the most general to the most particular.
fn tables(p: Profile) [3][]const readings.Definition {
  return .{ &readings.standard, p.vendor, p.model.readings };
}

/// The reading of an attribute, as the most particular table defines it, if one does.
pub fn definition(p: Profile, cluster: u16, attribute: u16) ?*const readings.Definition {
  const t = p.tables();
  var i = t.len;
  while (i > 0) {
    i -= 1;
    for (t[i]) |*d| {
      if (d.cluster == cluster and d.attribute == attribute) return d;
    }
  }
  return null;
}

/// The reading named `name` of an endpoint, as the most particular table that names it defines
/// it.
pub fn definitionNamed(
  p: Profile,
  e: *const State.Endpoint,
  name: []const u8,
) ?*const readings.Definition {
  const t = p.tables();
  var i = t.len;
  while (i > 0) {
    i -= 1;
    for (t[i]) |*listed| {
      if (!std.mem.eql(u8, listed.name, name) or !e.hasInput(listed.cluster)) continue;
      return p.definition(listed.cluster, listed.attribute).?;
    }
  }
  return null;
}

/// The device's readings, what matters most first: in the order of the most general table, each
/// as the most particular one defines it, then those only more particular tables define.
pub fn definitions(p: Profile) Definitions {
  return .{ .profile = p };
}

pub const Definitions = struct {
  profile: Profile,
  table: usize = 0,
  index: usize = 0,

  pub fn next(it: *Definitions) ?*const readings.Definition {
    const t = it.profile.tables();
    while (it.table < t.len) {
      if (it.index == t[it.table].len) {
        it.table += 1;
        it.index = 0;
        continue;
      }
      const listed = &t[it.table][it.index];
      it.index += 1;
      if (definedIn(t[0..it.table], listed)) continue;
      return it.profile.definition(listed.cluster, listed.attribute).?;
    }
    return null;
  }
};

/// Whether one of `t` defines the reading of `listed`'s attribute.
fn definedIn(t: []const []const readings.Definition, listed: *const readings.Definition) bool {
  for (t) |table| {
    for (table) |d| {
      if (d.cluster == listed.cluster and d.attribute == listed.attribute) return true;
    }
  }
  return false;
}

/// Whether the device, a thermostat, answers when asked its weekly schedule.
pub fn answersSchedule(p: Profile) bool {
  return p.model.answers_schedule;
}

/// Where the device counts time from, when it reads the coordinator's.
pub fn timeEpoch(p: Profile) @import("clock.zig").Epoch {
  return p.model.time_epoch;
}

/// A step of the device's setup, and whether the device may refuse it: the ZCL's steps are taken
/// whatever attributes the device has, a model's are known to suit it.
pub const Planned = struct {
  step: devices.Step,
  optional: bool,
};

/// The `index`th step of the device's setup, or null after the last: the model's steps, then the
/// ZCL's setup of each cluster of each endpoint that the model sets none up of.
pub fn step(p: Profile, d: *const State.Device, index: usize) ?Planned {
  if (index < p.model.steps.len) return .{ .step = p.model.steps[index], .optional = false };
  var n = p.model.steps.len;
  for (d.endpoints) |e| {
    for (&devices.standard_setups) |*setup| {
      if (!e.hasInput(setup.cluster) or p.modelSetsUp(e.id, setup.cluster)) continue;
      const count = 1 + setup.reports.len;
      if (index < n + count) {
        const i = index - n;
        return .{
          .optional = true,
          .step = if (i == 0)
            .{ .bind = .{ .endpoint = e.id, .cluster = setup.cluster } }
          else
            .{
              .report = .{
                .endpoint = e.id,
                .cluster = setup.cluster,
                .reporting = setup.reports[i - 1],
              },
            },
        };
      }
      n += count;
    }
  }
  return null;
}

/// Whether the model's steps set up a cluster of an endpoint.
fn modelSetsUp(p: Profile, endpoint: u8, cluster: u16) bool {
  for (p.model.steps) |s| {
    const e, const c = switch (s) {
      .bind => |b| .{ b.endpoint, b.cluster },
      .report => |r| .{ r.endpoint, r.cluster },
    };
    if (e == endpoint and c == cluster) return true;
  }
  return false;
}

const testing = std.testing;
const zcl = @import("zcl.zig");

test "a model's readings come before the ZCL's, and after them in its order" {
  const scaled: devices.Entry = .{
    .model = "test",
    .steps = &.{},
    .readings = &.{
      // Its own scale of a standard reading, and a reading the ZCL does not have.
      .{
        .cluster = 0x0402,
        .attribute = 0x0000,
        .name = "temperature",
        .unit = "°C",
        .divisor = 10,
      },
      .{ .cluster = 0x0b04, .attribute = 0x050b, .name = "power", .unit = "W", .divisor = 10 },
    },
  };
  const p: Profile = .{ .model = &scaled };
  try testing.expectEqual(10, p.definition(0x0402, 0x0000).?.divisor);
  try testing.expectEqual(100, p.definition(0x0405, 0x0000).?.divisor);
  try testing.expectEqual(null, p.definition(0x0402, 0x0001));

  var names: std.ArrayList([]const u8) = .empty;
  defer names.deinit(testing.allocator);
  var it = p.definitions();
  while (it.next()) |d| {
    try names.append(testing.allocator, d.name);
  }
  // The ZCL's, in its order, with the model's temperature in its place; then the model's power.
  try testing.expectEqual(readings.standard.len + 1, names.items.len);
  try testing.expectEqualStrings("power", names.items[names.items.len - 1]);
  it = p.definitions();
  while (it.next()) |d| {
    if (d.cluster == 0x0402 and d.attribute == 0x0000) {
      try testing.expectEqual(10, d.divisor);
    }
  }

  var clusters = [_]u16{ zcl.Cluster.temperature, zcl.Cluster.electrical_measurement };
  const endpoint: State.Endpoint = .{ .id = 1, .input_clusters = &clusters };
  try testing.expectEqual(10, p.definitionNamed(&endpoint, "temperature").?.divisor);
  try testing.expectEqualStrings("W", p.definitionNamed(&endpoint, "power").?.unit);
  try testing.expectEqual(null, p.definitionNamed(&endpoint, "humidity"));
}

test "the ZCL sets up the clusters a model does not, and a model its own" {
  var thermostat = [_]u16{
    zcl.Cluster.basic,
    zcl.Cluster.power_configuration,
    zcl.Cluster.thermostat,
  };
  var endpoints = [_]State.Endpoint{.{ .id = 1, .input_clusters = &thermostat }};
  const d: State.Device = .{ .ieee = 1, .nwk = 0x1234, .endpoints = &endpoints };
  // No entry: the thermostat's setup, then the battery's, all of which the device may refuse.
  const unknown_model: Profile = .{ .model = &unknown };
  var bound: [2]u16 = undefined;
  var n: usize = 0;
  var reports: usize = 0;
  while (unknown_model.step(&d, n)) |planned| : (n += 1) {
    try testing.expect(planned.optional);
    switch (planned.step) {
      .bind => |b| {
        bound[n - reports] = b.cluster;
        try testing.expectEqual(1, b.endpoint);
      },
      .report => reports += 1,
    }
  }
  try testing.expectEqual([2]u16{ zcl.Cluster.thermostat, zcl.Cluster.power_configuration }, bound);
  try testing.expectEqual(6, reports);

  // A model that sets up its battery itself: its steps, which it may not refuse, then the ZCL's
  // thermostat only.
  const own: devices.Entry = .{
    .model = "test",
    .steps = &.{.{ .bind = .{ .endpoint = 1, .cluster = zcl.Cluster.power_configuration } }},
  };
  const known: Profile = .{ .model = &own };
  try testing.expect(!known.step(&d, 0).?.optional);
  try testing.expectEqual(zcl.Cluster.thermostat, known.step(&d, 1).?.step.bind.cluster);
  try testing.expect(known.step(&d, 7) == null);
  try testing.expect(known.step(&d, 6) != null);
}
