//! Times as skepd writes them, in its log and its protocol: UTC, ISO 8601, to the millisecond;
//! and the local time's offset from UTC, which libskep gives devices with the time.

const std = @import("std");

const Io = std.Io;

/// The wall-clock time, in milliseconds since the epoch.
pub fn now(io: Io) i64 {
  return @intCast(@divTrunc(Io.Clock.real.now(io).nanoseconds, std.time.ns_per_ms));
}

/// A time in milliseconds since the epoch: 2026-11-16T21:39:12.250Z.
pub fn format(buffer: *[32]u8, time: i64) []const u8 {
  const ms: u64 = @intCast(@max(time, 0));
  const epoch: std.time.epoch.EpochSeconds = .{ .secs = ms / 1000 };
  const year_day = epoch.getEpochDay().calculateYearDay();
  const month_day = year_day.calculateMonthDay();
  const day = epoch.getDaySeconds();
  return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z", .{
    year_day.year,
    @backingInt(month_day.month),
    month_day.day_index + 1,
    day.getHoursIntoDay(),
    day.getMinutesIntoHour(),
    day.getSecondsIntoMinute(),
    ms % 1000,
  }) catch unreachable;
}

/// `struct tm`, as glibc and musl lay it out, with their tm_gmtoff and tm_zone.
const Tm = extern struct {
  sec: c_int,
  min: c_int,
  hour: c_int,
  mday: c_int,
  mon: c_int,
  year: c_int,
  wday: c_int,
  yday: c_int,
  isdst: c_int,
  gmtoff: c_long,
  zone: ?[*:0]const u8,
};

/// time_t is 64 bits in the musl skep is released with, and in glibc on 64-bit machines.
extern "c" fn localtime_r(timer: *const i64, result: *Tm) ?*Tm;

/// The local time's offset from UTC at `unix` seconds since 1970-01-01 UTC, daylight saving
/// included: what libc makes of the TZ variable and /etc/localtime; 0, UTC, if it cannot tell.
pub fn utcOffset(unix: i64) i32 {
  var tm: Tm = undefined;
  if (localtime_r(&unix, &tm) == null) return 0;
  return std.math.cast(i32, tm.gmtoff) orelse 0;
}

test "times are written in UTC, to the millisecond" {
  var buffer: [32]u8 = undefined;
  try std.testing.expectEqualStrings("1970-01-01T00:00:00.000Z", format(&buffer, 0));
  try std.testing.expectEqualStrings(
    "2026-11-16T21:39:12.250Z",
    format(&buffer, 1_794_865_152_250),
  );
}

test "the time zone's offset is libc's, within a day" {
  // Whatever the machine's zone: 2026-12-13 12:00:00 UTC.
  try std.testing.expect(@abs(utcOffset(1_796_904_000)) <= 16 * 3600);
}
