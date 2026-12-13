//! Firmware updates: the server side of the ZCL OTA Upgrade cluster, which the coordinator is.
//!
//! The application gives an image for a device. libskep tells the device there is one (Image
//! Notify), and the device then leads: it asks which image (Query Next Image), for its bytes a
//! block at a time (Image Block), and says how it ended (Upgrade End), after which it restarts
//! with it. libskep answers each, since the answers carry the sequence numbers of what they
//! answer. One update at a time.
//!
//! The message sequence, the block size and the times of an upgrade's end are zigbee-herdsman's
//! (src/controller/helpers/ota.ts and src/controller/model/device.ts), which devices are known
//! to take:
//!
//! Copyright (c) 2018 Koen Kanters, MIT License.

const std = @import("std");
const Context = @import("Context.zig");
const State = @import("State.zig");
const driver_layer = @import("driver/driver.zig");
const exchange = @import("exchange.zig");
const zcl = @import("zcl.zig");

const cluster = zcl.Cluster.ota_upgrade;
const commands = zcl.ClusterCommand.ota_upgrade;

/// `SKEP_MAX_IMAGE_SIZE`: more than any Zigbee device holds.
pub const max_image_size = 16 * 1024 * 1024;

/// The most bytes of the image in a block, if the device takes as many: what fits a frame
/// whatever the route to the device, and zigbee-herdsman's.
pub const block_size = 50;

/// How long a device that started may stay silent before its update is given up, in
/// milliseconds: some check the image for a long time before they say how it ended, and
/// Sonoff's valves pass a part of theirs on to a second chip.
pub const silence_time = 60 * 60 * 1000;

/// The ZCL statuses of the cluster.
pub const Status = struct {
  pub const unsupported_command: u8 = 0x81;
  pub const abort: u8 = 0x95;
  pub const no_image_available: u8 = 0x98;
};

/// The identifier an image starts with.
const magic = [4]u8{ 0x1e, 0xf1, 0xee, 0x0b };
/// The header without its optional fields.
const header_size = 56;

/// A firmware image: an OTA Upgrade file, of which libskep reads the header only. What follows
/// it is the device's to check: its elements and their signatures are its maker's.
pub const Image = struct {
  manufacturer_code: u16,
  type: u16,
  version: u32,
  /// The device it is for alone, if it says.
  destination: ?u64 = null,
  /// The hardware versions it is for, the least and the greatest, if it says.
  hardware: ?[2]u16 = null,
  /// The file, from its identifier, as long as its header says.
  bytes: []const u8,

  pub const Error = error{
    /// No OTA Upgrade file identifier in it.
    NotAnImage,
    /// Its header is shorter than its fields, or it is shorter than its header says.
    Malformed,
  };

  /// Reads the header of an image. What a maker put before the file's identifier, as some do, is
  /// skipped: devices take the file from its identifier.
  pub fn parse(file: []const u8) Error!Image {
    const at = std.mem.indexOf(u8, file, &magic) orelse return error.NotAnImage;
    const bytes = file[at..];
    if (bytes.len < header_size) return error.Malformed;
    const header_len = std.mem.readInt(u16, bytes[6..8], .little);
    const control = std.mem.readInt(u16, bytes[8..10], .little);
    const total = std.mem.readInt(u32, bytes[52..56], .little);
    var image: Image = .{
      .manufacturer_code = std.mem.readInt(u16, bytes[10..12], .little),
      .type = std.mem.readInt(u16, bytes[12..14], .little),
      .version = std.mem.readInt(u32, bytes[14..18], .little),
      .bytes = undefined,
    };
    // The optional fields, in this order: a security credential version, the device the file
    // is for, and the hardware versions it is for.
    var i: usize = header_size;
    if (control & 0x01 != 0) {
      i += 1;
    }
    if (control & 0x02 != 0) {
      if (bytes.len < i + 8) return error.Malformed;
      image.destination = std.mem.readInt(u64, bytes[i..][0..8], .little);
      i += 8;
    }
    if (control & 0x04 != 0) {
      if (bytes.len < i + 4) return error.Malformed;
      image.hardware = .{
        std.mem.readInt(u16, bytes[i..][0..2], .little),
        std.mem.readInt(u16, bytes[i + 2..][0..2], .little),
      };
      i += 4;
    }
    if (header_len < i or total < header_len or total > bytes.len) return error.Malformed;
    image.bytes = bytes[0..total];
    return image;
  }
};

/// An update under way.
pub const Update = struct {
  /// The request it ends.
  request: u32,
  device: u64,
  /// The application's file, copied, which `image` points into.
  file: []u8,
  image: Image,
  /// Given whatever version the device runs: an older one, or the same again.
  any_version: bool,
  /// When it is given up, wherever it is.
  deadline: u64,
  /// When the device last asked something of it, once it has: it started.
  heard_at: ?u64 = null,
  /// How much of the image the device was sent, as last reported.
  done: u32 = 0,
};

/// What a device asks about an image: the start of Query Next Image, Image Block and Image Page
/// requests alike.
const Asked = struct {
  control: u8,
  manufacturer_code: u16,
  type: u16,
  version: u32,
  /// What follows.
  rest: []const u8,

  fn parse(payload: []const u8) ?Asked {
    if (payload.len < 9) return null;
    return .{
      .control = payload[0],
      .manufacturer_code = std.mem.readInt(u16, payload[1..3], .little),
      .type = std.mem.readInt(u16, payload[3..5], .little),
      .version = std.mem.readInt(u32, payload[5..9], .little),
      .rest = payload[9..],
    };
  }
};

/// `SKEP_UPDATE_ANY_VERSION`.
pub const any_version_flag: c_uint = 1;

/// Starts an update, as `skep_update_firmware`.
pub fn start(
  ctx: *Context,
  ieee: u64,
  file: []const u8,
  flags: c_uint,
  deadline: u64,
  id: *u32,
) c_int {
  if (flags & ~any_version_flag != 0) return Context.err(.INVAL);
  if (ctx.status != .running or ctx.stopping) return Context.err(.NETDOWN);
  const d = ctx.state.?.device(ieee) orelse return Context.err(.NODEV);
  if (ctx.update != null) return Context.err(.BUSY);
  if (file.len > max_image_size) return Context.err(.FBIG);
  const parsed = Image.parse(file) catch return Context.err(.INVAL);
  if (d.endpoints.len == 0) return Context.err(.AGAIN);
  // The endpoint that updates the device: the one with the cluster's client side.
  const endpoint = for (d.endpoints) |e| {
    if (std.mem.indexOfScalar(u16, e.output_clusters, cluster) != null) break e.id;
  } else return Context.err(.OPNOTSUPP);
  if (parsed.destination) |destination| {
    if (destination != ieee) return Context.err(.NOEXEC);
  }
  const copy = ctx.gpa.dupe(u8, parsed.bytes) catch return Context.err(.NOMEM);
  var image = parsed;
  image.bytes = copy;

  // Image Notify, to that device alone: there is a new image, ask which. It answers nothing to
  // it, and asks when it likes.
  var built = exchange.zclFrame(ctx, d, endpoint, cluster, .{
    .cluster_specific = true,
    .from_server = true,
    .disable_default_response = true,
    .sequence = 0,
    .command = commands.image_notify,
  });
  var w = exchange.payloadWriter(&built.frame);
  // No more than the query jitter, 100: every device told asks.
  w.writeAll(&.{ 0x00, 100 }) catch unreachable;
  exchange.payloadWritten(&built.frame, &w);
  const request = ctx.newRequest();
  exchange.add(ctx, .{
    .id = 0,
    .device = ieee,
    .purpose = .{ .notify = request },
    .frame = built.frame,
    .is_zdo = false,
    .sequence = built.sequence,
    .deadline = deadline,
  }) catch {
    ctx.gpa.free(copy);
    return Context.err(.NOMEM);
  };
  ctx.update = .{
    .request = request,
    .device = ieee,
    .file = copy,
    .image = image,
    .any_version = flags & any_version_flag != 0,
    .deadline = deadline,
  };
  id.* = request;
  ctx.kick();
  return 0;
}

/// Forgets the update, without a word to anyone.
pub fn drop(ctx: *Context) void {
  const u = ctx.update orelse return;
  ctx.gpa.free(u.file);
  ctx.update = null;
}

fn notifyOf(id: u32, e: *const exchange.Exchange) bool {
  return e.purpose == .notify and e.purpose.notify == id;
}

/// Ends the update, and its request, which a spare event tells.
fn end(ctx: *Context, error_code: c_int, status: u8) void {
  const u = ctx.update orelse return;
  _ = ctx.exchanges.take(u.request, notifyOf);
  drop(ctx);
  ctx.requestEnded(u.request, error_code, status);
}

/// Ends the update as canceled, if it is the request `id`, or whichever it is for null: spare
/// event or not. Returns whether it did.
pub fn cancel(ctx: *Context, id: ?u32) bool {
  const u = ctx.update orelse return false;
  if (id != null and id.? != u.request) return false;
  _ = ctx.exchanges.take(u.request, notifyOf);
  drop(ctx);
  ctx.cancelRequest(u.request);
  return true;
}

/// The device of the update left for good.
pub fn forget(ctx: *Context, ieee: u64) void {
  const u = ctx.update orelse return;
  if (u.device == ieee) {
    _ = cancel(ctx, null);
  }
}

/// The Image Notify could not be given to the device: one that is not there, or the deadline.
/// Delivered, it ends without a word, and the update waits for the device to ask.
pub fn notifyEnded(ctx: *Context, id: u32, outcome: exchange.Outcome) void {
  const u = ctx.update orelse return;
  if (u.request != id) return;
  const code = switch (outcome) {
    .failed => |code| code,
    else => return,
  };
  if (code == Context.err(.CANCELED)) {
    _ = cancel(ctx, null);
  } else {
    end(ctx, code, 0);
  }
}

/// When the update is given up, if nothing happens.
pub fn nextDeadline(ctx: *const Context) ?u64 {
  const u = ctx.update orelse return null;
  var next = u.deadline;
  if (u.heard_at) |t| {
    next = @min(next, t +| silence_time);
  }
  return if (next == exchange.never) null else next;
}

/// Gives the update up if it is overdue. The caller made sure a spare event was left.
pub fn checkTimes(ctx: *Context) void {
  const due = nextDeadline(ctx) orelse return;
  if (ctx.now >= due) {
    end(ctx, Context.err(.TIMEDOUT), 0);
  }
}

/// A command of the cluster from a device. Returns whether it was answered here, and is not to
/// be reported as a command: what belongs to an update under way. The others are the
/// application's to hear of, and a query is answered that there is no image.
pub fn onCommand(
  ctx: *Context,
  d: *const State.Device,
  frame: *const driver_layer.Frame,
  parsed: zcl.Frame,
) bool {
  const h = parsed.header;
  var answer: zcl.Header = .{
    .cluster_specific = true,
    .manufacturer_code = h.manufacturer_code,
    .from_server = true,
    .disable_default_response = true,
    .sequence = h.sequence,
    .command = commands.image_block_response,
  };
  const updating = if (ctx.update) |*u| u.device == d.ieee else false;
  switch (h.command) {
    commands.query_next_image => {
      answer.command = commands.query_next_image_response;
      if (updating) {
        if (query(ctx, &ctx.update.?, d, frame, answer, parsed.payload)) return true;
      }
      exchange.reply(ctx, d, frame, answer, &.{ Status.no_image_available });
      return updating;
    },
    commands.image_block_request => {
      if (updating) {
        if (block(ctx, &ctx.update.?, d, frame, answer, parsed.payload)) return true;
      }
      // An image libskep is not giving, after a restart or a cancellation: no more of it.
      exchange.reply(ctx, d, frame, answer, &.{ Status.abort });
      return updating;
    },
    commands.image_page_request => {
      if (!updating) {
        exchange.reply(ctx, d, frame, answer, &.{ Status.abort });
        return false;
      }
      // Pages are the server's to support or not: the device then asks block by block.
      ctx.update.?.heard_at = ctx.now;
      answer.cluster_specific = false;
      answer.command = zcl.Command.default_response;
      exchange.reply(ctx, d, frame, answer, &.{ h.command, Status.unsupported_command });
      return true;
    },
    commands.upgrade_end_request => {
      if (!updating or parsed.payload.len < 1) return false;
      const u = &ctx.update.?;
      const status = parsed.payload[0];
      if (status == zcl.Status.success) {
        // Upgrade End Response: this image, now. A current time of 0 makes the upgrade time a
        // delay, in seconds.
        answer.command = commands.upgrade_end_response;
        var payload: [16]u8 = undefined;
        var w: std.Io.Writer = .fixed(&payload);
        writeImage(&w, u.image) catch unreachable;
        w.writeInt(u32, 0, .little) catch unreachable;
        w.writeInt(u32, 1, .little) catch unreachable;
        exchange.reply(ctx, d, frame, answer, w.buffered());
      } else {
        answer.cluster_specific = false;
        answer.command = zcl.Command.default_response;
        exchange.reply(ctx, d, frame, answer, &.{ h.command, zcl.Status.success });
      }
      end(ctx, 0, status);
      return true;
    },
    else => return false,
  }
}

fn writeImage(w: *std.Io.Writer, image: Image) error{ WriteFailed }!void {
  try w.writeInt(u16, image.manufacturer_code, .little);
  try w.writeInt(u16, image.type, .little);
  try w.writeInt(u32, image.version, .little);
}

/// The device of the update asks which image there is: this one, if it is for it, and newer than
/// what it runs unless any version goes. Returns whether it was answered.
fn query(
  ctx: *Context,
  u: *Update,
  d: *const State.Device,
  frame: *const driver_layer.Frame,
  answer: zcl.Header,
  payload: []const u8,
) bool {
  const asked = Asked.parse(payload) orelse return false;
  const image = u.image;
  var fits = asked.manufacturer_code == image.manufacturer_code and asked.type == image.type;
  // Its hardware version, if it gives it, within those the image is for, if it says.
  if (asked.control & 0x01 != 0 and asked.rest.len >= 2) {
    if (image.hardware) |range| {
      const hardware = std.mem.readInt(u16, asked.rest[0..2], .little);
      fits = fits and hardware >= range[0] and hardware <= range[1];
    }
  }
  const error_code: ?c_int = if (!fits)
    Context.err(.NOEXEC)
  else if (!u.any_version and asked.version >= image.version)
    Context.err(.ALREADY)
  else
    null;
  if (error_code) |code| {
    exchange.reply(ctx, d, frame, answer, &.{ Status.no_image_available });
    end(ctx, code, 0);
    return true;
  }
  var response: [13]u8 = undefined;
  var w: std.Io.Writer = .fixed(&response);
  w.writeByte(zcl.Status.success) catch unreachable;
  writeImage(&w, image) catch unreachable;
  w.writeInt(u32, @intCast(image.bytes.len), .little) catch unreachable;
  exchange.reply(ctx, d, frame, answer, w.buffered());
  u.heard_at = ctx.now;
  return true;
}

/// The device of the update asks for a block of the image. Returns whether it was given one:
/// not if it asks for another image, or for what is past this one's end.
fn block(
  ctx: *Context,
  u: *Update,
  d: *const State.Device,
  frame: *const driver_layer.Frame,
  answer: zcl.Header,
  payload: []const u8,
) bool {
  const asked = Asked.parse(payload) orelse return false;
  const image = u.image;
  if (asked.manufacturer_code != image.manufacturer_code or asked.type != image.type or
    asked.version != image.version or asked.rest.len < 5) {
    return false;
  }
  const offset = std.mem.readInt(u32, asked.rest[0..4], .little);
  if (offset > image.bytes.len) return false;
  const size = @min(asked.rest[4], block_size, image.bytes.len - offset);
  var response: [14 + block_size]u8 = undefined;
  var w: std.Io.Writer = .fixed(&response);
  w.writeByte(zcl.Status.success) catch unreachable;
  writeImage(&w, image) catch unreachable;
  w.writeInt(u32, offset, .little) catch unreachable;
  w.writeByte(@intCast(size)) catch unreachable;
  w.writeAll(image.bytes[offset..][0..size]) catch unreachable;
  exchange.reply(ctx, d, frame, answer, w.buffered());
  u.heard_at = ctx.now;

  // How far it is, each time a hundredth more of the image went: a block asked again says
  // nothing new.
  const total: u64 = image.bytes.len;
  const done: u64 = offset + size;
  if (done * 100 / total > @as(u64, u.done) * 100 / total or (done == total and u.done != total)) {
    u.done = @intCast(done);
    const event = ctx.spares.pop().?;
    event.type = .update_progress;
    event.request = u.request;
    event.device = u.device;
    event.update_done = u.done;
    event.update_total = @intCast(total);
    ctx.events.push(event);
  }
  return true;
}

const testing = std.testing;

/// An image's header, for tests: of 56 bytes, or more with its optional fields.
pub fn testHeader(
  buffer: []u8,
  control: u16,
  optional: []const u8,
  payload_len: u32,
) []u8 {
  const header_len: u16 = @intCast(header_size + optional.len);
  const total = header_len + payload_len;
  @memset(buffer[0..total], 0xa5);
  @memcpy(buffer[0..4], &magic);
  std.mem.writeInt(u16, buffer[4..6], 0x0100, .little);
  std.mem.writeInt(u16, buffer[6..8], header_len, .little);
  std.mem.writeInt(u16, buffer[8..10], control, .little);
  std.mem.writeInt(u16, buffer[10..12], 0x1286, .little);
  std.mem.writeInt(u16, buffer[12..14], 0x2007, .little);
  std.mem.writeInt(u32, buffer[14..18], 0x1409, .little);
  std.mem.writeInt(u16, buffer[18..20], 2, .little);
  @memset(buffer[20..52], 0);
  std.mem.writeInt(u32, buffer[52..56], total, .little);
  @memcpy(buffer[header_size..][0..optional.len], optional);
  return buffer[0..total];
}

test "an image's header says what it is for" {
  var buffer: [256]u8 = undefined;
  const plain = try Image.parse(testHeader(&buffer, 0, &.{}, 100));
  try testing.expectEqual(0x1286, plain.manufacturer_code);
  try testing.expectEqual(0x2007, plain.type);
  try testing.expectEqual(0x1409, plain.version);
  try testing.expectEqual(156, plain.bytes.len);
  try testing.expectEqual(null, plain.destination);
  try testing.expectEqual(null, plain.hardware);

  // Every optional field: a credential version, a device, hardware versions.
  const optional = [_]u8{ 3, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11, 0x00, 1, 0, 4, 0 };
  const full = try Image.parse(testHeader(&buffer, 0x07, &optional, 10));
  try testing.expectEqual(0x0011223344556677, full.destination.?);
  try testing.expectEqual([2]u16{ 1, 4 }, full.hardware.?);
  try testing.expectEqual(header_size + 13 + 10, full.bytes.len);
}

test "what a maker wraps an image in is skipped, and what follows it left out" {
  var buffer: [256]u8 = undefined;
  @memset(buffer[0..16], 0x11);
  const image = testHeader(buffer[16..], 0, &.{}, 20);
  @memset(buffer[16 + image.len..][0..8], 0x22);
  const parsed = try Image.parse(buffer[0..16 + image.len + 8]);
  try testing.expectEqual(image.len, parsed.bytes.len);
  try testing.expectEqualSlices(u8, &magic, parsed.bytes[0..4]);
}

test "what is not an image, or not a whole one, is refused" {
  var buffer: [256]u8 = undefined;
  try testing.expectError(error.NotAnImage, Image.parse("not an image at all"));
  try testing.expectError(error.NotAnImage, Image.parse(""));
  const image = testHeader(&buffer, 0, &.{}, 100);
  // Cut short: in its header, and in what follows.
  try testing.expectError(error.Malformed, Image.parse(image[0..40]));
  try testing.expectError(error.Malformed, Image.parse(image[0..image.len - 1]));
  // A header shorter than the fields it says it has.
  std.mem.writeInt(u16, image[8..10], 0x02, .little);
  try testing.expectError(error.Malformed, Image.parse(image));
  // A size smaller than its header.
  std.mem.writeInt(u16, image[8..10], 0, .little);
  std.mem.writeInt(u32, image[52..56], 10, .little);
  try testing.expectError(error.Malformed, Image.parse(image));
}

test "fuzz: whatever the file, reading its header is safe" {
  try testing.fuzz(
    {},
    struct {
      fn one(_: void, smith: *testing.Smith) !void {
        var buffer: [512]u8 = undefined;
        const len = smith.slice(&buffer);
        const image = Image.parse(buffer[0..len]) catch return;
        try testing.expect(image.bytes.len >= header_size);
        try testing.expect(image.bytes.len <= len);
      }
    }.one,
    .{},
  );
}
