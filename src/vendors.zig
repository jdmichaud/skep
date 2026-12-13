//! The vendors whose clusters libskep knows, and their readings: for the devices compatible with
//! a vendor, those of its manufacturer code that have its cluster, whatever their model.

const std = @import("std");
const State = @import("State.zig");
const readings = @import("readings.zig");
const sonoff = @import("vendors/sonoff.zig");

pub const Vendor = struct {
  manufacturer_code: u16,
  cluster: u16,
  readings: []const readings.Definition,
};

pub const all = [_]Vendor{.{
  .manufacturer_code = sonoff.manufacturer_code,
  .cluster = sonoff.cluster,
  .readings = &sonoff.definitions,
}};

/// The vendor a device is compatible with, if any.
pub fn of(d: *const State.Device) ?*const Vendor {
  const node = d.node orelse return null;
  for (&all) |*v| {
    if (v.manufacturer_code != node.manufacturer_code) continue;
    for (d.endpoints) |e| {
      if (e.hasInput(v.cluster)) return v;
    }
  }
  return null;
}

test "a device is compatible with a vendor by its manufacturer code and the vendor's cluster" {
  var with = [_]u16{ 0x0000, 0x0201, sonoff.cluster };
  var without = [_]u16{ 0x0000, 0x0201 };
  var endpoints = [_]State.Endpoint{.{ .id = 1, .input_clusters = &with }};
  var d: State.Device = .{
    .ieee = 1,
    .nwk = 0x1234,
    .node = .{
      .type = .end_device,
      .manufacturer_code = sonoff.manufacturer_code,
      .rx_on_when_idle = false,
    },
    .endpoints = &endpoints,
  };
  try std.testing.expectEqual(&all[0], of(&d).?);
  // Another vendor's device, with a cluster of the same number.
  d.node.?.manufacturer_code = 0x1407;
  try std.testing.expectEqual(null, of(&d));
  // Sonoff's, without the cluster.
  d.node.?.manufacturer_code = sonoff.manufacturer_code;
  endpoints[0].input_clusters = &without;
  try std.testing.expectEqual(null, of(&d));
  d.node = null;
  try std.testing.expectEqual(null, of(&d));
}
