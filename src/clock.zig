//! The wall-clock time, which the application gives with `skep_set_time()`, since libskep reads
//! no clock but the monotonic one it is given; and the coordinator's Time cluster made of it, for
//! the devices that read it, thermostats following a weekly schedule among them.

const std = @import("std");
const zcl = @import("zcl.zig");

/// The wall-clock time at a moment of libskep's monotonic clock, which it counts on from.
pub const Wall = struct {
  /// Seconds since 1970-01-01 UTC, at `at`.
  unix_time: i64,
  /// Milliseconds, on libskep's monotonic clock.
  at: u64,
  /// The local time's offset from UTC, in seconds, daylight saving included.
  offset: i32,

  /// Seconds since 1970-01-01 UTC at `now`, on libskep's monotonic clock.
  pub fn unixAt(w: Wall, now: u64) i64 {
    const elapsed: i64 = if (now >= w.at)
      @intCast((now - w.at) / 1000)
    else
      -@as(i64, @intCast((w.at - now) / 1000));
    return w.unix_time + elapsed;
  }
};

/// Where devices count time from: the ZCL's 2000-01-01 UTC, or 1970-01-01, as some models do.
pub const Epoch = enum { zcl, unix };

/// 2000-01-01 UTC, in seconds since 1970-01-01 UTC.
pub const zcl_epoch = 946_684_800;
/// The most an offset from UTC is: no time zone is 16 hours away from it.
pub const max_offset = 16 * 3600;

/// Whether the application's time and offset make sense: from 2000, as the ZCL counts, until its
/// 32-bit times run out, and an offset of a time zone.
pub fn valid(unix_time: i64, offset: i32) bool {
  return unix_time >= zcl_epoch and
    unix_time - zcl_epoch < std.math.maxInt(u32) - max_offset and
    @abs(offset) <= max_offset;
}

/// TimeStatus, as zigbee-herdsman's coordinator answers it: master clock (bit 0), master for the
/// time zone and daylight saving (bit 2), superseding other servers (bit 3); not synchronized,
/// which a master is not.
const time_status = 0b1101;

/// The value of an attribute of the coordinator's Time cluster at `now`, for a device counting
/// from `epoch`; null for one it has no value of. The time zone holds the whole offset, daylight
/// saving included, so the daylight saving shift is 0, and the standard time is the local time.
pub fn attribute(w: Wall, epoch: Epoch, id: u16, now: u64) ?zcl.Value {
  const unix = w.unixAt(now);
  const time: u64 = @intCast(
    switch (epoch) {
      .zcl => unix - zcl_epoch,
      .unix => unix,
    },
  );
  const local: u64 = @intCast(@as(i64, @intCast(time)) + w.offset);
  const A = zcl.AttributeId.time;
  return switch (id) {
    A.time => .unsigned(zcl.Type.utc_time, time),
    A.time_status => .unsigned(zcl.Type.bitmap8, time_status),
    A.time_zone => .signed(zcl.Type.int32, w.offset),
    A.dst_shift => .signed(zcl.Type.int32, 0),
    A.standard_time, A.local_time => .unsigned(zcl.Type.uint32, local),
    else => null,
  };
}

const testing = std.testing;

test "the time devices read is the application's, counted on, from their epoch" {
  // 2026-12-13 12:00:00 UTC, at 5000 ms on libskep's clock, in Paris in winter.
  const w: Wall = .{ .unix_time = 1_796_904_000, .at = 5000, .offset = 3600 };
  try testing.expectEqual(1_796_904_000 + 61, w.unixAt(66_000));
  const A = zcl.AttributeId.time;
  // Seconds since 2000 by default, since 1970 for the models that count so.
  try testing.expectEqual(1_796_904_000 - zcl_epoch, attribute(w, .zcl, A.time, 5000).?.v.u);
  try testing.expectEqual(1_796_904_000, attribute(w, .unix, A.time, 5000).?.v.u);
  try testing.expectEqual(zcl.Type.utc_time, attribute(w, .zcl, A.time, 5000).?.type);
  try testing.expectEqual(1_796_904_000 + 3600, attribute(w, .unix, A.local_time, 5000).?.v.u);
  try testing.expectEqual(3600, attribute(w, .zcl, A.time_zone, 5000).?.v.i);
  try testing.expectEqual(0b1101, attribute(w, .zcl, A.time_status, 5000).?.v.u);
  // DstStart: none.
  try testing.expect(attribute(w, .zcl, 0x0003, 5000) == null);

  try testing.expect(valid(1_796_904_000, 3600));
  try testing.expect(valid(1_796_904_000, -9 * 3600));
  try testing.expect(!valid(1_796_904_000, 17 * 3600));
  try testing.expect(!valid(100, 0));
}
