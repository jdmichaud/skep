//! libskep, a small Zigbee stack: the root of the library, which exports the C API declared in
//! `include/skep.h`. The functions here only translate between C and Context.zig and Event.zig.
//!
//! The API is implemented as milestones need it; functions skep.h declares and this file does not
//! export yet are still to come.

const std = @import("std");
const build_options = @import("build_options");
const CAllocator = @import("allocator.zig").CAllocator;
/// For skepd's tests, which give the sim driver its devices.
pub const Context = @import("Context.zig");
const Event = @import("Event.zig");
const State = @import("State.zig");
const requests = @import("requests.zig");
pub const firmware = @import("firmware.zig");
const setup = @import("setup.zig");
const readings = @import("readings.zig");
const Profile = @import("profile.zig");
const clock = @import("clock.zig");
const schedule = @import("schedule.zig");
pub const zcl = @import("zcl.zig");
pub const sim = @import("driver/sim/sim.zig");
const driver_layer = @import("driver/driver.zig");

/// Version of libskep, taken from `.version` in `build.zig.zon`.
pub const version: std.SemanticVersion = std.SemanticVersion.parse(build_options.version) catch
  @compileError("invalid version in build.zig.zon");

const err = Context.err;

export fn skep_version() u32 {
  return @intCast(version.major << 16 | version.minor << 8 | version.patch);
}

export fn skep_new(allocator: ?*const CAllocator, seed: ?*const [32]u8, ctx: ?*?*Context) c_int {
  const out = ctx orelse return err(.INVAL);
  const s = seed orelse return err(.INVAL);
  if (allocator) |a| {
    if (!a.valid()) return err(.INVAL);
  }
  out.* = Context.create(if (allocator) |a| a.* else null, s.*) catch return err(.NOMEM);
  return 0;
}

export fn skep_free(ctx: ?*Context) void {
  if (ctx) |c| {
    c.destroy();
  }
}

export fn skep_set_option(ctx: *Context, name: ?[*:0]const u8, value: ?[*:0]const u8) c_int {
  return ctx.setOption(
    std.mem.span(name orelse return err(.INVAL)),
    std.mem.span(value orelse return err(.INVAL)),
  );
}

export fn skep_get_serial_defaults(
  ctx: *const Context,
  baudrate: *c_uint,
  flow_control: *c_int,
) c_int {
  const defaults = ctx.serialDefaults() catch |e| return switch (e) {
    error.NoDriver => err(.INVAL),
    error.NotSerial => err(.OPNOTSUPP),
  };
  baudrate.* = defaults.baudrate;
  flow_control.* = @backingInt(defaults.flow_control);
  return 0;
}

export fn skep_start(ctx: *Context) c_int {
  return ctx.start();
}

export fn skep_stop(ctx: *Context) c_int {
  return ctx.stop();
}

export fn skep_link_lost(ctx: *Context) void {
  ctx.linkLost();
}

export fn skep_input(ctx: *Context, data: [*]const u8, len: usize, now: u64) c_int {
  return ctx.input(data[0..len], now);
}

export fn skep_output(ctx: *Context, data: *[*]const u8) usize {
  const bytes = ctx.output();
  data.* = bytes.ptr;
  return bytes.len;
}

export fn skep_rotate_network_key(ctx: *Context, how: c_int, request: *u32) c_int {
  return ctx.rotateNetworkKey(@fromBackingInt(@intCast(how)), request);
}

export fn skep_output_done(ctx: *Context, len: usize, now: u64) void {
  ctx.outputDone(len, now);
}

export fn skep_next_deadline(ctx: *const Context, deadline: *u64) c_int {
  deadline.* = ctx.nextDeadline() orelse return 0;
  return 1;
}

export fn skep_advance(ctx: *Context, now: u64) c_int {
  return ctx.advance(now);
}

export fn skep_set_time(ctx: *Context, unix_time: i64, utc_offset: i32, now: u64) c_int {
  if (!clock.valid(unix_time, utc_offset)) return err(.INVAL);
  ctx.wall = .{ .unix_time = unix_time, .at = now, .offset = utc_offset };
  return 0;
}

export fn skep_next_event(ctx: *Context) ?*Event {
  return ctx.nextEvent();
}

export fn skep_event_free(event: ?*Event) void {
  if (event) |e| {
    e.destroy();
  }
}

export fn skep_event_get_type(event: *const Event) c_int {
  return @backingInt(event.type);
}

export fn skep_event_get_device(event: *const Event) u64 {
  return event.device;
}

export fn skep_event_get_error(event: *const Event) c_int {
  return event.error_code;
}

export fn skep_event_get_removed(event: *const Event) c_int {
  return @intFromBool(event.removed);
}

export fn skep_event_get_network_origin(event: *const Event) c_int {
  return @backingInt(event.origin);
}

export fn skep_event_get_log(event: *const Event, message: *[*:0]const u8) c_int {
  message.* = event.log();
  return event.log_level;
}

export fn skep_permit_join(ctx: *Context, seconds: c_uint, request: *u32) c_int {
  return ctx.permitJoin(seconds, request);
}

export fn skep_event_get_request(event: *const Event) u32 {
  return event.request;
}

export fn skep_event_get_status(event: *const Event) u8 {
  return event.status;
}

export fn skep_event_get_duration(event: *const Event) c_uint {
  return event.duration;
}

export fn skep_export_state(ctx: *const Context, buf: ?[*]u8, size: usize, len: *usize) c_int {
  const out: []u8 = if (buf) |b| b[0..size] else if (size == 0) &.{} else return err(.INVAL);
  return ctx.exportState(out, len);
}

export fn skep_refresh_state(ctx: *Context, request: *u32) c_int {
  return ctx.refreshState(request);
}

export fn skep_import_state(ctx: *Context, data: ?[*]const u8, len: usize) c_int {
  const bytes: []const u8 = if (data) |d| d[0..len] else if (len == 0) &.{} else return err(.INVAL);
  return ctx.importState(bytes);
}

export fn skep_event_get_endpoint(event: *const Event) u8 {
  return event.endpoint;
}

export fn skep_event_get_cluster(event: *const Event) u16 {
  return event.cluster;
}

export fn skep_event_get_manufacturer_code(event: *const Event) u16 {
  return event.manufacturer_code;
}

export fn skep_event_get_attribute_count(event: *const Event) usize {
  return event.attribute_count;
}

export fn skep_event_get_attribute(
  event: *const Event,
  index: usize,
  attribute: *Event.Attribute,
) c_int {
  if (index >= event.attribute_count) return err(.INVAL);
  attribute.* = event.attributes[index];
  return 0;
}

export fn skep_event_get_reading(
  event: *const Event,
  index: usize,
  reading: *Event.CReading,
) c_int {
  if (index >= event.attribute_count) return err(.INVAL);
  const r = event.attribute_readings[index] orelse return err(.NOENT);
  reading.* = .{
    .name = r.name,
    .unit = r.unit,
    .value = r.value,
    .boolean = @intFromBool(r.boolean),
  };
  return 0;
}

const ReadingSource = readings.CSource;

export fn skep_device_get_readings(
  ctx: *const Context,
  ieee: u64,
  sources: ?[*]ReadingSource,
  capacity: usize,
  count: *usize,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  if (!interviewed(d)) return err(.AGAIN);
  if (capacity > 0 and sources == null) return err(.INVAL);
  var n: usize = 0;
  // What matters most first, as the profile lists them.
  var definitions = Profile.of(d).definitions();
  while (definitions.next()) |definition| {
    for (d.endpoints) |e| {
      if (!e.hasInput(definition.cluster)) continue;
      const settable_range = readings.range(definition, limitsOf(d, e.id, definition));
      if (n < capacity) {
        sources.?[n] = .{
          .endpoint = e.id,
          .cluster = definition.cluster,
          .attribute = definition.attribute,
          .settable = @intFromBool(definition.set != null),
          .boolean = @intFromBool(readings.isBoolean(definition)),
          .min = settable_range[0],
          .max = settable_range[1],
          .name = definition.name.ptr,
          .unit = definition.unit.ptr,
        };
      }
      n += 1;
    }
  }
  count.* = n;
  return 0;
}

const ReadingValue = readings.CValue;

export fn skep_device_get_reading_values(
  ctx: *const Context,
  ieee: u64,
  endpoint: u8,
  reading: [*:0]const u8,
  values: ?[*]ReadingValue,
  capacity: usize,
  count: *usize,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  if (!interviewed(d)) return err(.AGAIN);
  if (capacity > 0 and values == null) return err(.INVAL);
  const e = for (d.endpoints) |*e| {
    if (e.id == endpoint) break e;
  } else return err(.NOENT);
  const definition = Profile.of(d).definitionNamed(e, std.mem.span(reading)) orelse
    return err(.NOENT);
  for (definition.values[0..@min(capacity, definition.values.len)], 0..) |v, i| {
    values.?[i] = .{ .value = @floatFromInt(v.value), .name = v.name.ptr };
  }
  count.* = definition.values.len;
  return 0;
}

export fn skep_event_get_command(event: *const Event) u8 {
  return event.command;
}

// libskep decodes the arguments of no command yet: the payload holds them.
export fn skep_event_get_argument_count(_: *const Event, _: *usize) c_int {
  return err(.OPNOTSUPP);
}

export fn skep_event_get_argument(_: *const Event, _: usize, _: *zcl.Value) c_int {
  return err(.OPNOTSUPP);
}

export fn skep_event_get_payload(event: *const Event, len: *usize) [*]const u8 {
  len.* = event.payload_len;
  return &event.payload;
}

export fn skep_get_devices(
  ctx: *const Context,
  devices: ?[*]u64,
  capacity: usize,
  count: *usize,
) c_int {
  const known = if (ctx.state) |*s| s.devices.items else &.{};
  count.* = known.len;
  if (capacity > 0) {
    const out = devices orelse return err(.INVAL);
    for (known[0..@min(capacity, known.len)], 0..) |d, i| {
      out[i] = d.ieee;
    }
  }
  return 0;
}

/// The device of IEEE address `ieee`, or a negative errno value.
fn deviceOf(ctx: *const Context, ieee: u64) union(enum) {
  device: *const State.Device,
  err: c_int,
} {
  const s = if (ctx.state) |*s| s else return .{ .err = err(.NODEV) };
  return .{ .device = s.device(ieee) orelse return .{ .err = err(.NODEV) } };
}

export fn skep_device_get_node(
  ctx: *const Context,
  ieee: u64,
  node_type: *c_int,
  manufacturer_code: *u16,
  rx_on_when_idle: *c_int,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  const node = d.node orelse return err(.AGAIN);
  node_type.* = @backingInt(node.type);
  manufacturer_code.* = node.manufacturer_code;
  rx_on_when_idle.* = @intFromBool(node.rx_on_when_idle);
  return 0;
}

export fn skep_device_get_short_address(ctx: *const Context, ieee: u64, address: *u16) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  address.* = d.nwk orelse return err(.AGAIN);
  return 0;
}

/// Copies a string of a device into `buf`, NUL-terminated and cut short if needed, and returns
/// its full length.
fn copyText(text: ?[]const u8, buf: ?[*]u8, size: usize) c_int {
  const t = text orelse return err(.AGAIN);
  if (size > 0) {
    const out = buf orelse return err(.INVAL);
    const len = @min(t.len, size - 1);
    @memcpy(out[0..len], t[0..len]);
    out[len] = 0;
  }
  return @intCast(t.len);
}

export fn skep_device_get_manufacturer(
  ctx: *const Context,
  ieee: u64,
  buf: ?[*]u8,
  size: usize,
) c_int {
  return switch (deviceOf(ctx, ieee)) {
    .device => |d| copyText(d.manufacturer, buf, size),
    .err => |e| e,
  };
}

export fn skep_device_get_model(ctx: *const Context, ieee: u64, buf: ?[*]u8, size: usize) c_int {
  return switch (deviceOf(ctx, ieee)) {
    .device => |d| copyText(d.model, buf, size),
    .err => |e| e,
  };
}

/// Whether the device's endpoints are known yet.
fn interviewed(d: *const State.Device) bool {
  return switch (d.progress.stage) {
    .node, .endpoints => d.endpoints.len > 0,
    else => true,
  };
}

export fn skep_device_get_endpoints(
  ctx: *const Context,
  ieee: u64,
  endpoints: ?[*]u8,
  capacity: usize,
  count: *usize,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  if (!interviewed(d)) return err(.AGAIN);
  count.* = d.endpoints.len;
  if (capacity > 0) {
    const out = endpoints orelse return err(.INVAL);
    for (d.endpoints[0..@min(capacity, d.endpoints.len)], 0..) |e, i| {
      out[i] = e.id;
    }
  }
  return 0;
}

export fn skep_device_get_endpoint(
  ctx: *const Context,
  ieee: u64,
  endpoint: u8,
  profile: *u16,
  device_type: *u16,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  if (!interviewed(d)) return err(.AGAIN);
  const e = d.endpoint(endpoint) orelse return err(.NOENT);
  profile.* = e.profile;
  device_type.* = e.device;
  return 0;
}

export fn skep_device_get_clusters(
  ctx: *const Context,
  ieee: u64,
  endpoint: u8,
  side: c_int,
  clusters: ?[*]u16,
  capacity: usize,
  count: *usize,
) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  if (!interviewed(d)) return err(.AGAIN);
  const e = d.endpoint(endpoint) orelse return err(.NOENT);
  const list = switch (std.enums.fromInt(ClusterSide, side) orelse return err(.INVAL)) {
    .input => e.input_clusters,
    .output => e.output_clusters,
  };
  count.* = list.len;
  if (capacity > 0) {
    const out = clusters orelse return err(.INVAL);
    @memcpy(out[0..@min(capacity, list.len)], list[0..@min(capacity, list.len)]);
  }
  return 0;
}

export fn skep_device_get_setup(ctx: *const Context, ieee: u64, setup_state: *c_int) c_int {
  const d = switch (deviceOf(ctx, ieee)) {
    .device => |d| d,
    .err => |e| return e,
  };
  const setup_state_of: Setup = switch (d.progress.stage) {
    .ready => .ready,
    .failed => .failed,
    else => .pending,
  };
  setup_state.* = @backingInt(setup_state_of);
  return 0;
}

/// The enums of skep.h that libskep has no type of its own for; abi_test.zig checks their values,
/// and those of the types libskep has, against the header.
pub const ClusterSide = enum(c_int) { input = 0, output = 1 };
pub const Setup = enum(c_int) { pending = 0, ready = 1, failed = 2 };

export fn skep_setup_device(ctx: *Context, ieee: u64) c_int {
  return ctx.setupDevice(ieee);
}

export fn skep_remove_device(ctx: *Context, ieee: u64, deadline: u64, request: *u32) c_int {
  return requests.remove(ctx, ieee, deadline, request);
}

export fn skep_read_attributes(
  ctx: *Context,
  target: *const requests.Target,
  ids: ?[*]const u16,
  count: usize,
  deadline: u64,
  request: *u32,
) c_int {
  const list = if (ids) |i| i[0..count] else return err(.INVAL);
  return requests.read(ctx, target, list, deadline, request);
}

export fn skep_write_attributes(
  ctx: *Context,
  target: *const requests.Target,
  attributes: ?[*]const Event.Attribute,
  count: usize,
  deadline: u64,
  request: *u32,
) c_int {
  const list = if (attributes) |a| a[0..count] else return err(.INVAL);
  return requests.write(ctx, target, list, deadline, request);
}

export fn skep_configure_reporting(
  ctx: *Context,
  target: *const requests.Target,
  reporting: ?[*]const requests.Reporting,
  count: usize,
  deadline: u64,
  request: *u32,
) c_int {
  const list = if (reporting) |r| r[0..count] else return err(.INVAL);
  return requests.configure(ctx, target, list, deadline, request);
}

export fn skep_bind(
  ctx: *Context,
  target: *const requests.Target,
  deadline: u64,
  request: *u32,
) c_int {
  return requests.bind(ctx, target, false, deadline, request);
}

export fn skep_unbind(
  ctx: *Context,
  target: *const requests.Target,
  deadline: u64,
  request: *u32,
) c_int {
  return requests.bind(ctx, target, true, deadline, request);
}

export fn skep_send_command(
  ctx: *Context,
  target: *const requests.Target,
  command: u8,
  arguments: ?[*]const zcl.Value,
  count: usize,
  deadline: u64,
  request: *u32,
) c_int {
  const list: []const zcl.Value = if (arguments) |a|
    a[0..count]
  else if (count == 0)
    &.{}
  else
    return err(.INVAL);
  return requests.command(ctx, target, command, list, deadline, request);
}

const Setting = readings.CSetting;

export fn skep_set_reading(
  ctx: *Context,
  setting: *const Setting,
  reading: [*:0]const u8,
  value: f64,
  deadline: u64,
  request: *u32,
) c_int {
  const e = switch (endpointOf(ctx, setting)) {
    .endpoint => |e| e,
    .err => |code| return code,
  };
  const definition = Profile.of(e.device).definitionNamed(e.endpoint, std.mem.span(reading)) orelse
    return err(.NOENT);
  if (definition.set == null) return err(.OPNOTSUPP);
  const limits = limitsOf(e.device, e.endpoint.id, definition);
  const action = readings.setting(definition, value, setting.transition, limits) catch |why|
    return settingErr(why);
  return switch (action) {
    .command => |command| sendSetting(ctx, setting, definition.cluster, command, deadline, request),
    .write => |w| requests.setting(
      ctx,
      &targetOf(setting, definition.cluster),
      w.attribute,
      w.value,
      deadline,
      request,
    ),
  };
}

/// `struct skep_transition`.
pub const Transition = extern struct {
  minute: u16,
  heating_setpoint: f64,
  reserved: [2]u64 = @splat(0),
};

const thermostat = zcl.Cluster.thermostat;
const SKEP_MAX_TRANSITIONS = schedule.max_transitions;

export fn skep_set_schedule(
  ctx: *Context,
  setting: *const Setting,
  days: u8,
  transitions: ?[*]const Transition,
  count: usize,
  deadline: u64,
  request: *u32,
) c_int {
  const e = switch (endpointOf(ctx, setting)) {
    .endpoint => |e| e,
    .err => |code| return code,
  };
  if (!e.endpoint.hasInput(thermostat)) return err(.NOENT);
  if (count > schedule.max_transitions or (count > 0 and transitions == null)) return err(.INVAL);
  var list: [schedule.max_transitions]schedule.Transition = undefined;
  for (transitions.?[0..count], list[0..count]) |t, *l| {
    if (!std.mem.allEqual(u64, &t.reserved, 0)) return err(.INVAL);
    l.* = .{ .minute = t.minute, .heating_setpoint = t.heating_setpoint };
  }
  var payload: [3 + 4 * schedule.max_transitions]u8 = undefined;
  var w: std.Io.Writer = .fixed(&payload);
  schedule.writeSet(&w, days, list[0..count]) catch return err(.INVAL);
  return requests.rawCommand(
    ctx,
    &targetOf(setting, thermostat),
    .set_schedule,
    zcl.ClusterCommand.thermostat.set_weekly_schedule,
    w.buffered(),
    deadline,
    request,
  );
}

export fn skep_get_schedule(
  ctx: *Context,
  setting: *const Setting,
  day: u8,
  deadline: u64,
  request: *u32,
) c_int {
  const e = switch (endpointOf(ctx, setting)) {
    .endpoint => |e| e,
    .err => |code| return code,
  };
  if (!e.endpoint.hasInput(thermostat)) return err(.NOENT);
  // One day: a thermostat answers as many responses as days asked, and a request ends with one.
  if (@popCount(day) != 1) return err(.INVAL);
  // A model known to refuse: not asked in vain.
  if (!Profile.of(e.device).answersSchedule()) return err(.OPNOTSUPP);
  var payload: [2]u8 = undefined;
  var w: std.Io.Writer = .fixed(&payload);
  schedule.writeGet(&w, day) catch unreachable;
  return requests.rawCommand(
    ctx,
    &targetOf(setting, thermostat),
    .schedule,
    zcl.ClusterCommand.thermostat.get_weekly_schedule,
    w.buffered(),
    deadline,
    request,
  );
}

export fn skep_event_get_schedule(
  event: *const Event,
  days: *u8,
  transitions: ?[*]Transition,
  capacity: usize,
  count: *usize,
) c_int {
  if (event.type != .request_done and event.type != .command) return err(.INVAL);
  if (event.cluster != thermostat or
    event.command != zcl.ClusterCommand.thermostat.get_weekly_schedule_response) {
    return err(.INVAL);
  }
  if (capacity > 0 and transitions == null) return err(.INVAL);
  const day = schedule.parse(event.payload[0..event.payload_len]) catch return err(.PROTO);
  days.* = day.days;
  for (day.transitions[0..@min(capacity, day.count)], 0..) |t, i| {
    transitions.?[i] = .{ .minute = t.minute, .heating_setpoint = t.heating_setpoint };
  }
  count.* = day.count;
  return 0;
}

export fn skep_device_get_schedule(
  ctx: *const Context,
  device: u64,
  day: u8,
  transitions: ?[*]Transition,
  capacity: usize,
  count: *usize,
  unix_time: *i64,
) c_int {
  const d = ctx.state.?.device(device) orelse return err(.NODEV);
  if (@popCount(day) != 1 or (capacity > 0 and transitions == null)) return err(.INVAL);
  const week = d.schedule orelse return err(.NOENT);
  const kept = week[@ctz(day)] orelse return err(.NOENT);
  for (kept.transitions[0..@min(capacity, kept.count)], 0..) |t, i| {
    transitions.?[i] = .{
      .minute = t.minute,
      .heating_setpoint = @as(f64, @floatFromInt(t.heating_setpoint)) / 100,
    };
  }
  count.* = kept.count;
  unix_time.* = kept.unix_time orelse 0;
  return 0;
}

export fn skep_set_color(
  ctx: *Context,
  setting: *const Setting,
  rgb: u32,
  deadline: u64,
  request: *u32,
) c_int {
  const e = switch (endpointOf(ctx, setting)) {
    .endpoint => |e| e,
    .err => |code| return code,
  };
  if (!e.endpoint.hasInput(color_control)) return err(.NOENT);
  const command = readings.colorSetting(rgb, setting.transition) catch |why| return settingErr(why);
  return sendSetting(ctx, setting, color_control, command, deadline, request);
}

/// -ERANGE for a value out of the reading's range, -EINVAL for one that is not a value at all.
fn settingErr(e: readings.SettingError) c_int {
  return switch (e) {
    error.OutOfRange => err(.RANGE),
    error.Invalid => err(.INVAL),
  };
}

const color_control = zcl.Cluster.color_control;

/// The device's own limits of a reading's attribute on an endpoint, from the bounds its
/// interview read: a light's range of colour temperatures.
fn limitsOf(d: *const State.Device, endpoint: u8, definition: *const readings.Definition) ?[2]i64 {
  const bounds = readings.boundsOf(definition) orelse return null;
  return readings.deviceLimits(
    definition,
    d.attribute(endpoint, definition.cluster, bounds[0]),
    d.attribute(endpoint, definition.cluster, bounds[1]),
  );
}

/// Where a setting of a reading of `cluster` goes.
fn targetOf(setting: *const Setting, cluster: u16) requests.Target {
  return .{
    .device = setting.device,
    .endpoint = setting.endpoint,
    .cluster = cluster,
    .manufacturer_code = 0,
    .reserved = @splat(0),
  };
}

const SettingEndpoint = struct {
  device: *const State.Device,
  endpoint: *const State.Endpoint,
};

/// The device and endpoint a setting goes to, once the device is interviewed.
fn endpointOf(ctx: *Context, setting: *const Setting) union(enum) {
  endpoint: SettingEndpoint,
  err: c_int,
} {
  if (!std.mem.allEqual(u32, &setting.reserved, 0)) return .{ .err = err(.INVAL) };
  const d = switch (deviceOf(ctx, setting.device)) {
    .device => |d| d,
    .err => |e| return .{ .err = e },
  };
  if (!interviewed(d)) return .{ .err = err(.AGAIN) };
  for (d.endpoints) |*e| {
    if (e.id == setting.endpoint) return .{ .endpoint = .{ .device = d, .endpoint = e } };
  }
  return .{ .err = err(.NOENT) };
}

fn sendSetting(
  ctx: *Context,
  setting: *const Setting,
  cluster: u16,
  command: readings.Command,
  deadline: u64,
  request: *u32,
) c_int {
  return requests.command(
    ctx,
    &targetOf(setting, cluster),
    command.id,
    command.arguments[0..command.count],
    deadline,
    request,
  );
}

export fn skep_update_firmware(
  ctx: *Context,
  device: u64,
  image: ?[*]const u8,
  size: usize,
  flags: c_uint,
  deadline: u64,
  request: *u32,
) c_int {
  const bytes = image orelse return err(.INVAL);
  return firmware.start(ctx, device, bytes[0..size], flags, deadline, request);
}

export fn skep_event_get_progress(event: *const Event, done: *u32, total: *u32) c_int {
  if (event.type != .update_progress) return err(.INVAL);
  done.* = event.update_done;
  total.* = event.update_total;
  return 0;
}

export fn skep_cancel(ctx: *Context, request: u32) c_int {
  return ctx.cancel(request);
}

export fn skep_get_network(
  ctx: *const Context,
  channel: *u8,
  pan_id: *u16,
  extended_pan_id: *u64,
) c_int {
  const network = ctx.network orelse return err(.NETDOWN);
  channel.* = network.channel;
  pan_id.* = network.pan_id;
  extended_pan_id.* = network.extended_pan_id;
  return 0;
}

// Tests: the C API as an application uses it, with the sim driver.

const testing = std.testing;

/// A context on the testing allocator, with a fixed seed.
fn testContext(allocator: *const std.mem.Allocator) !*Context {
  const c: CAllocator = .wrap(allocator);
  var ctx: ?*Context = null;
  if (skep_new(&c, &@splat(7), &ctx) != 0) return error.OutOfMemory;
  return ctx.?;
}

/// Runs the loop once, as an application would, and returns the type of the next event.
fn nextEventType(ctx: *Context) !?c_int {
  if (skep_advance(ctx, 0) != 0) return error.OutOfMemory;
  const event = skep_next_event(ctx) orelse return null;
  defer skep_event_free(event);
  return skep_event_get_type(event);
}

test "the version is build.zig.zon's" {
  try testing.expectEqual(version.minor, skep_version() >> 8 & 0xff);
}

test "a context needs a seed, and a valid allocator" {
  var ctx: ?*Context = null;
  const c: CAllocator = .wrap(&testing.allocator);
  try testing.expectEqual(err(.INVAL), skep_new(&c, null, &ctx));
  var incomplete = c;
  incomplete.alloc = null;
  try testing.expectEqual(err(.INVAL), skep_new(&incomplete, &@splat(0), &ctx));
  try testing.expectEqual(null, ctx);
}

test "the port's flow control reaches the driver" {
  for ([_]struct { [:0]const u8, bool }{.{ "hardware", false }, .{ "software", true }}) |case| {
    const ctx = try testContext(&testing.allocator);
    defer skep_free(ctx);
    try testing.expectEqual(0, skep_set_option(ctx, "driver", "ezsp"));
    try testing.expectEqual(0, skep_set_option(ctx, "flow-control", case[0]));
    try testing.expectEqual(0, skep_start(ctx));
    try testing.expectEqual(
      case[1],
      ctx.driver.?.ezsp.driver.channel.link.options.software_flow_control,
    );
  }
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(err(.INVAL), skep_set_option(ctx, "flow-control", "xon"));
  try testing.expectEqual(0, skep_set_option(ctx, "tx-power", "-3"));
  try testing.expectEqual(-3, ctx.options.tx_power.?);
  try testing.expectEqual(err(.INVAL), skep_set_option(ctx, "tx-power", "200"));
}

test "the sim driver resumes the network of the simulated dongle" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(err(.INVAL), skep_start(ctx));
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  var baudrate: c_uint = 0;
  var flow_control: c_int = 0;
  try testing.expectEqual(err(.OPNOTSUPP), skep_get_serial_defaults(ctx, &baudrate, &flow_control));
  ctx.sim_dongle.network = sim.testNetwork(.{
    .channel = 20,
    .pan_id = 0x1a62,
    .extended_pan_id = 0xdddddddddddddddd,
  });

  try testing.expectEqual(0, skep_start(ctx));
  try testing.expectEqual(err(.BUSY), skep_start(ctx));
  try testing.expectEqual(err(.BUSY), skep_set_option(ctx, "channel", "11"));
  try testing.expectEqual(0, skep_set_option(ctx, "log-level", "info"));

  try testing.expectEqual(0, skep_advance(ctx, 0));
  const log = skep_next_event(ctx).?;
  var message: [*:0]const u8 = undefined;
  try testing.expectEqual(@backingInt(Event.Type.log), skep_event_get_type(log));
  try testing.expectEqual(2, skep_event_get_log(log, &message));
  try testing.expectEqualStrings(
    "resumed the dongle's network: channel 20, PAN ID 0x1a62 (simulated dongle)",
    std.mem.span(message),
  );
  skep_event_free(log);
  const started = skep_next_event(ctx).?;
  defer skep_event_free(started);
  try testing.expectEqual(@backingInt(Event.Type.started), skep_event_get_type(started));
  try testing.expectEqual(
    @backingInt(Event.Origin.resumed),
    skep_event_get_network_origin(started),
  );

  var channel: u8 = 0;
  var pan_id: u16 = 0;
  var extended_pan_id: u64 = 0;
  try testing.expectEqual(0, skep_get_network(ctx, &channel, &pan_id, &extended_pan_id));
  try testing.expectEqual(20, channel);
  // The state comes from the dongle's network.
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));

  // Stopping refreshes the state first: the dongle's counters moved.
  ctx.driver.?.sim.network.?.security.network_frame_counter = 1234;
  try testing.expectEqual(0, skep_stop(ctx));
  try testing.expectEqual(0, skep_stop(ctx));
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));
  try testing.expectEqual(@backingInt(Event.Type.stopped), try nextEventType(ctx));
  try testing.expectEqual(1234, ctx.state.?.network_frame_counter);
  try testing.expectEqual(
    err(.NETDOWN),
    skep_get_network(ctx, &channel, &pan_id, &extended_pan_id),
  );
  try testing.expectEqual(err(.NETDOWN), skep_stop(ctx));
}

/// Starts the context and returns how the network came up.
fn startedOrigin(ctx: *Context) !c_int {
  try testing.expectEqual(0, skep_start(ctx));
  for (0..10) |_| {
    if (skep_advance(ctx, 0) != 0) return error.OutOfMemory;
    const event = skep_next_event(ctx) orelse continue;
    defer skep_event_free(event);
    if (skep_event_get_type(event) == @backingInt(Event.Type.started)) {
      return skep_event_get_network_origin(event);
    }
  }
  return error.TestExpectedStarted;
}

test "a dongle without a network forms one, as the options say" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(0, skep_set_option(ctx, "channel", "25"));
  try testing.expectEqual(0, skep_set_option(ctx, "pan-id", "1a62"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  var channel: u8 = 0;
  var pan_id: u16 = 0;
  var extended_pan_id: u64 = 0;
  try testing.expectEqual(0, skep_get_network(ctx, &channel, &pan_id, &extended_pan_id));
  try testing.expectEqual(25, channel);
  try testing.expectEqual(0x1a62, pan_id);
  try testing.expect(extended_pan_id != 0);
  // The seed chose the extended PAN ID: the same seed chooses it again.
  const again = try testContext(&testing.allocator);
  defer skep_free(again);
  try testing.expectEqual(0, skep_set_option(again, "driver", "sim"));
  try testing.expectEqual(0, skep_set_option(again, "pan-id", "1a62"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(again));
  try testing.expectEqual(extended_pan_id, again.network.?.extended_pan_id);
}

test "replace-network replaces the dongle's network with a new one" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(0, skep_set_option(ctx, "replace-network", "yes"));
  ctx.sim_dongle.network = sim.testNetwork(.{
    .channel = 20,
    .pan_id = 0x1a62,
    .extended_pan_id = 1,
  });
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  try testing.expectEqual(15, ctx.network.?.channel);
  try testing.expect(ctx.network.?.extended_pan_id != 1);
}

test "a lost link stops at once, and events outlive their context" {
  const ctx = try testContext(&testing.allocator);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  ctx.sim_dongle.network = sim.testNetwork(.{ .channel = 15, .pan_id = 1, .extended_pan_id = 1 });
  try testing.expectEqual(0, skep_start(ctx));
  try testing.expectEqual(@backingInt(Event.Type.started), try nextEventType(ctx));
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));
  skep_link_lost(ctx);
  const stopped = skep_next_event(ctx).?;
  skep_free(ctx);
  try testing.expectEqual(err(.NOTCONN), skep_event_get_error(stopped));
  skep_event_free(stopped);
}

test "the ezsp driver suggests the dongle's serial settings" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "ezsp"));
  var baudrate: c_uint = 0;
  var flow_control: c_int = 0;
  try testing.expectEqual(0, skep_get_serial_defaults(ctx, &baudrate, &flow_control));
  try testing.expectEqual(115200, baudrate);
  try testing.expectEqual(1, flow_control);
  try testing.expectEqual(0, skep_start(ctx));
  var out: [*]const u8 = undefined;
  // A cancel byte and RST, for the dongle.
  try testing.expectEqual(5, skep_output(ctx, &out));
}

test "devices join while the window is open" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  var request: u32 = 0;
  try testing.expectEqual(err(.NETDOWN), skep_permit_join(ctx, 60, &request));
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));

  try testing.expectEqual(err(.INVAL), skep_permit_join(ctx, 255, &request));
  try testing.expectEqual(0, skep_permit_join(ctx, 60, &request));
  try testing.expect(request != 0);
  var second: u32 = 0;
  try testing.expectEqual(err(.NOBUFS), skep_permit_join(ctx, 60, &second));
  try testing.expectEqual(0, skep_advance(ctx, 0));
  // The window opens, then the request ends once the routers are told.
  const window = skep_next_event(ctx).?;
  defer skep_event_free(window);
  try testing.expectEqual(@backingInt(Event.Type.permit_join), skep_event_get_type(window));
  try testing.expectEqual(60, skep_event_get_duration(window));
  const done = skep_next_event(ctx).?;
  defer skep_event_free(done);
  try testing.expectEqual(@backingInt(Event.Type.request_done), skep_event_get_type(done));
  try testing.expectEqual(request, skep_event_get_request(done));
  try testing.expectEqual(0, skep_event_get_error(done));
  // Told with a broadcast.
  const broadcast = ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1];
  try testing.expect(broadcast.broadcast);
  try testing.expectEqual(0xfffc, broadcast.address);
  try testing.expectEqual(0x0036, broadcast.cluster);

  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0012345678, .nwk = 0x1234, .kind = .joined });
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0012345678, .nwk = 0x1234, .kind = .rejoined });
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0012345678, .nwk = 0x1234, .kind = .left });
  try testing.expectEqual(0, skep_advance(ctx, 0));
  const joined = skep_next_event(ctx).?;
  defer skep_event_free(joined);
  try testing.expectEqual(@backingInt(Event.Type.device_joined), skep_event_get_type(joined));
  try testing.expectEqual(0x00124b0012345678, skep_event_get_device(joined));
  // The new device is in the state; the rejoin, with the same address, is only logged.
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));
  // Gone by itself: not removed.
  const gone = skep_next_event(ctx).?;
  defer skep_event_free(gone);
  try testing.expectEqual(@backingInt(Event.Type.device_left), skep_event_get_type(gone));
  try testing.expectEqual(0, skep_event_get_removed(gone));
}

/// Exports the state into a buffer of the testing allocator.
fn exportState(ctx: *Context) ![]u8 {
  var len: usize = 0;
  try testing.expectEqual(err(.NOBUFS), skep_export_state(ctx, null, 0, &len));
  const buf = try testing.allocator.alloc(u8, len);
  errdefer testing.allocator.free(buf);
  try testing.expectEqual(0, skep_export_state(ctx, buf.ptr, buf.len, &len));
  try testing.expectEqual(buf.len, len);
  return buf;
}

test "devices libskep does not know are recorded only while the trust center admits them" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(0, skep_set_option(ctx, "log-level", "warning"));
  _ = try startedOrigin(ctx);
  const sim_driver = &ctx.driver.?.sim;
  // With no window open: a rejoin, a join, and an announcement, the last from the device itself.
  sim_driver.device(.{ .ieee = 0x00124b0000000001, .nwk = 0x1001, .kind = .rejoined });
  sim_driver.device(.{ .ieee = 0x00124b0000000002, .nwk = 0x1002, .kind = .joined });
  sim_driver.receive(announcement(0x1003, 0x1003, 0x00124b0000000003));
  for (0..3) |_| {
    const logged = (try nextOfType(ctx, .log)) orelse return error.TestExpectedLog;
    defer skep_event_free(logged);
    try testing.expect(
      std.mem.indexOf(u8, std.mem.span(logged.log()), "no join window open") != null,
    );
  }
  try testing.expectEqual(null, try nextEventType(ctx));
  try testing.expectEqual(0, ctx.state.?.devices.items.len);

  // A window open: an announcement from another address than the one it announces is not the
  // device's; the device's own is.
  try openWindow(ctx);
  sim_driver.receive(announcement(0x2222, 0x1003, 0x00124b0000000003));
  sim_driver.receive(announcement(0x1003, 0x0000, 0x00124b0000000003));
  try testing.expectEqual(null, try nextEventType(ctx));
  sim_driver.receive(announcement(0x1003, 0x1003, 0x00124b0000000003));
  skep_event_free((try nextOfType(ctx, .device_joined)).?);
  // An unknown device rejoining while the window is open is new: it is set up.
  sim_driver.device(.{ .ieee = 0x00124b0000000001, .nwk = 0x1001, .kind = .rejoined });
  const joined = (try nextOfType(ctx, .device_joined)).?;
  defer skep_event_free(joined);
  try testing.expectEqual(0x00124b0000000001, skep_event_get_device(joined));
  try testing.expectEqual(2, ctx.state.?.devices.items.len);

  // Once the window ends, known devices still rejoin, and move.
  sim_driver.windowEnds();
  skep_event_free((try nextOfType(ctx, .permit_join)).?);
  sim_driver.device(.{ .ieee = 0x00124b0000000001, .nwk = 0x1010, .kind = .rejoined });
  skep_event_free((try nextOfType(ctx, .state_changed)).?);
  try testing.expectEqual(0x1010, ctx.state.?.device(0x00124b0000000001).?.nwk);
}

test "libskep records so many devices, and no more" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(0, skep_set_option(ctx, "log-level", "warning"));
  _ = try startedOrigin(ctx);
  const s = &ctx.state.?;
  for (0..State.max_devices) |i| {
    _ = try s.noteDevice(testing.allocator, 0x00124b0000000000 + i, null);
  }
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b00ffffffff, .nwk = 0x1001, .kind = .joined });
  const logged = (try nextOfType(ctx, .log)).?;
  defer skep_event_free(logged);
  try testing.expect(
    std.mem.indexOf(u8, std.mem.span(logged.log()), "1024 devices at most") != null,
  );
  try testing.expectEqual(null, s.device(0x00124b00ffffffff));
  try testing.expectEqual(State.max_devices, s.devices.items.len);
}

test "a join window that ends on its own is closed on the trust center too" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  try openWindow(ctx);
  const sim_driver = &ctx.driver.?.sim;
  try testing.expectEqual(Context.max_permit_join, sim_driver.permitted);
  sim_driver.windowEnds();
  const closed = (try nextOfType(ctx, .permit_join)).?;
  defer skep_event_free(closed);
  try testing.expectEqual(0, skep_event_get_duration(closed));
  // Closed by libskep, which tells the routers too, and reports nothing more.
  try testing.expectEqual(0, sim_driver.permitted);
  try testing.expectEqual(0x0036, sim_driver.sent[sim_driver.sent_len - 1].cluster);
  try testing.expectEqual(null, try nextEventType(ctx));
  try testing.expect(!ctx.admitting);
  // Stopping with no window open refreshes, and stops.
  try testing.expectEqual(0, skep_stop(ctx));
  skep_event_free((try nextOfType(ctx, .stopped)).?);
}

test "a refresh cannot replace the network's keys" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  const key = ctx.state.?.network_key;
  const security = &ctx.driver.?.sim.network.?.security;
  security.network_key = @splat(0xee);
  security.network_frame_counter = 5;
  var request: u32 = 0;
  try testing.expectEqual(0, skep_refresh_state(ctx, &request));
  const logged = (try nextOfType(ctx, .log)) orelse return error.TestExpectedLog;
  defer skep_event_free(logged);
  try testing.expect(std.mem.indexOf(u8, std.mem.span(logged.log()), "refresh ignored") != null);
  skep_event_free((try nextOfType(ctx, .request_done)).?);
  try testing.expectEqual(key, ctx.state.?.network_key);
}

test "a device that rejoins before the network is known is not a crash" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  // A network forming: the state is made once it is formed.
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(0, skep_start(ctx));
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0000000001, .nwk = 0x1001, .kind = .rejoined });
  skep_event_free((try nextOfType(ctx, .started)).?);
  try testing.expectEqual(null, ctx.state.?.device(0x00124b0000000001));
}

/// A Device_annce from `from`, announcing `ieee` at `nwk`.
fn announcement(from: u16, nwk: u16, ieee: u64) driver_layer.Frame {
  var frame: driver_layer.Frame = .{
    .address = from,
    .profile = 0x0000,
    .cluster = 0x0013,
    .source_endpoint = 0,
    .destination_endpoint = 0,
  };
  var payload: [12]u8 = undefined;
  payload[0] = 1;
  std.mem.writeInt(u16, payload[1..3], nwk, .little);
  std.mem.writeInt(u64, payload[3..11], ieee, .little);
  payload[11] = 0x8e;
  frame.setPayload(&payload);
  return frame;
}

/// Opens the join window, as an application does before devices join.
fn openWindow(ctx: *Context) !void {
  var request: u32 = 0;
  try testing.expectEqual(0, skep_permit_join(ctx, Context.max_permit_join, &request));
  skep_event_free((try nextOfType(ctx, .request_done)) orelse return error.TestExpectedRequestDone);
}

/// The events up to the next of type `wanted`, which is returned: null if there is none.
fn nextOfType(ctx: *Context, wanted: Event.Type) !?*Event {
  for (0..100) |_| {
    if (skep_advance(ctx, 0) != 0) return error.OutOfMemory;
    const event = skep_next_event(ctx) orelse return null;
    if (skep_event_get_type(event) == @backingInt(wanted)) return event;
    skep_event_free(event);
  }
  return null;
}

test "the state is exported, and brings the network back onto a new dongle" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  var len: usize = 0;
  try testing.expectEqual(err(.NODATA), skep_export_state(ctx, null, 0, &len));
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));
  var request: u32 = 0;
  try testing.expectEqual(0, skep_permit_join(ctx, 60, &request));
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0012345678, .nwk = 0x1234, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .state_changed)).?);
  skep_event_free((try nextOfType(ctx, .request_done)).?);
  try testing.expectEqual(null, try nextEventType(ctx));
  // A refresh reports the counters that moved, then ends.
  ctx.driver.?.sim.network.?.security.network_frame_counter = 5000;
  ctx.driver.?.sim.network.?.security.trust_center_frame_counter = 70;
  try testing.expectEqual(0, skep_refresh_state(ctx, &request));
  var second: u32 = 0;
  try testing.expectEqual(err(.NOBUFS), skep_refresh_state(ctx, &second));
  try testing.expectEqual(@backingInt(Event.Type.state_changed), try nextEventType(ctx));
  const done = skep_next_event(ctx).?;
  try testing.expectEqual(request, skep_event_get_request(done));
  skep_event_free(done);
  const saved = try exportState(ctx);
  defer testing.allocator.free(saved);
  try testing.expect(std.mem.indexOf(u8, saved, "\"frame_counter\": 5000") != null);
  try testing.expect(std.mem.indexOf(u8, saved, "\"ieee_address\": \"00124b0012345678\"") != null);

  // A new dongle, of another IEEE address and without a network.
  const new = try testContext(&testing.allocator);
  defer skep_free(new);
  try testing.expectEqual(0, skep_set_option(new, "driver", "sim"));
  try testing.expectEqual(err(.INVAL), skep_import_state(new, saved.ptr, saved.len - 10));
  try testing.expectEqual(0, skep_import_state(new, saved.ptr, saved.len));
  new.sim_dongle.ieee = 0x0200_0000_0000_0002;
  try testing.expectEqual(@backingInt(Event.Origin.restored), try startedOrigin(new));
  try testing.expectEqual(err(.BUSY), skep_import_state(new, saved.ptr, saved.len));
  const network = new.driver.?.sim.network.?;
  try testing.expectEqual(ctx.network.?, network.network);
  try testing.expectEqual(ctx.state.?.network_key, network.security.network_key);
  // The counters, with the margin for frames sent since the state was saved.
  try testing.expectEqual(5000 + 100000, network.security.network_frame_counter);
  try testing.expectEqual(70 + 100000, network.security.trust_center_frame_counter);
  try testing.expectEqual(0x00124b0012345678, new.state.?.devices.items[0].ieee);
  try testing.expectEqual(0x0200_0000_0000_0002, new.state.?.coordinator_ieee);
  // Another coordinator: devices count its frames apart, from 0.
  try testing.expect(!new.driver.?.sim.formed.?.counters_required);
}

test "a dongle whose counters fell behind the state's gets them back" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  ctx.driver.?.sim.network.?.security.network_frame_counter = 5000;
  var request: u32 = 0;
  try testing.expectEqual(0, skep_refresh_state(ctx, &request));
  skep_event_free((try nextOfType(ctx, .request_done)).?);
  const saved = try exportState(ctx);
  defer testing.allocator.free(saved);

  // The same dongle, its network and keys, but its counter far below.
  const again = try testContext(&testing.allocator);
  defer skep_free(again);
  try testing.expectEqual(0, skep_set_option(again, "driver", "sim"));
  try testing.expectEqual(0, skep_import_state(again, saved.ptr, saved.len));
  again.sim_dongle.network = ctx.driver.?.sim.network;
  again.sim_dongle.network.?.security.network_frame_counter = 10;
  try testing.expectEqual(@backingInt(Event.Origin.restored), try startedOrigin(again));
  const formed = again.driver.?.sim.formed.?;
  try testing.expect(formed.restore);
  // The devices know this coordinator, and its counters.
  try testing.expect(formed.counters_required);
  try testing.expectEqual(
    5000 + 100000,
    again.driver.?.sim.network.?.security.network_frame_counter,
  );
}

test "a network the dongle does not coordinate is not taken" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  // A router in someone's network.
  ctx.sim_dongle.network = sim.testNetwork(.{
    .channel = 20,
    .pan_id = 0x1a62,
    .extended_pan_id = 1,
  });
  ctx.sim_dongle.coordinator = false;
  try testing.expectEqual(0, skep_start(ctx));
  const stopped = (try nextOfType(ctx, .stopped)).?;
  defer skep_event_free(stopped);
  try testing.expectEqual(err(.EXIST), skep_event_get_error(stopped));
  try testing.expectEqual(null, ctx.state);
  // Unless replace-network lets libskep form one in its place.
  try testing.expectEqual(0, skep_set_option(ctx, "replace-network", "yes"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  try testing.expect(ctx.network.?.extended_pan_id != 1);
}

test "a dongle holding another network is not overwritten without replace-network" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  const saved = try exportState(ctx);
  defer testing.allocator.free(saved);

  const other = try testContext(&testing.allocator);
  defer skep_free(other);
  try testing.expectEqual(0, skep_set_option(other, "driver", "sim"));
  try testing.expectEqual(0, skep_import_state(other, saved.ptr, saved.len));
  other.sim_dongle.network = sim.testNetwork(.{
    .channel = 20,
    .pan_id = 0x1a62,
    .extended_pan_id = 1,
  });
  try testing.expectEqual(0, skep_start(other));
  const stopped = (try nextOfType(other, .stopped)).?;
  defer skep_event_free(stopped);
  try testing.expectEqual(err(.EXIST), skep_event_get_error(stopped));

  try testing.expectEqual(0, skep_set_option(other, "replace-network", "yes"));
  try testing.expectEqual(@backingInt(Event.Origin.restored), try startedOrigin(other));
  try testing.expectEqual(ctx.network.?, other.network.?);
}

/// A context with the sim driver, whose network holds `devices`, started.
fn simContext(allocator: *const std.mem.Allocator, devices: []sim.Device) !*Context {
  const ctx = try testContext(allocator);
  errdefer skep_free(ctx);
  ctx.sim_dongle.devices = devices;
  if (skep_set_option(ctx, "driver", "sim") != 0) return error.TestUnexpectedResult;
  if (try startedOrigin(ctx) != @backingInt(Event.Origin.formed)) return error.TestUnexpectedResult;
  return ctx;
}

const sensor_ieee = 0xf44250000d350000;

const bulb_ieee = 0xc4d7fdba7b600000;

/// A ThirdReality ZL4 bulb, as it answers its interview.
fn simBulb() sim.Device {
  return .{
    .ieee = bulb_ieee,
    .nwk = 0x6442,
    .model = "3RCB02070Z",
    .input_clusters = &.{ 0x0000, 0x0003, 0x0004, 0x0005, 0x0006, 0x0008, 0x0300, 0xff04 },
    .color_temperature_range = .{ 142, 454 },
  };
}

test "with setup interview, a device is interviewed and set up no further" {
  var devices = [_]sim.Device{ simBulb() };
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  ctx.sim_dongle.devices = &devices;
  try testing.expectEqual(0, skep_set_option(ctx, "setup", "interview"));
  try testing.expectEqual(err(.INVAL), skep_set_option(ctx, "setup", "some"));
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = bulb_ieee, .nwk = 0x6442, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  try testing.expectEqualStrings("3RCB02070Z", ctx.state.?.device(bulb_ieee).?.model.?);
  try testing.expectEqual(0, devices[0].binds);
  try testing.expectEqual(0, devices[0].configurations);
}

test "a bulb is bound and configured to report its state" {
  var devices = [_]sim.Device{ simBulb() };
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = bulb_ieee, .nwk = 0x6442, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  try testing.expectEqual(3, devices[0].binds);
  try testing.expectEqual(7, devices[0].configurations);
}

/// Sets a reading of the bulb, and returns the ZCL frame it got, once it answered.
fn setBulb(ctx: *Context, reading: [*:0]const u8, value: f64, transition: f64) ![]const u8 {
  var request: u32 = 0;
  const setting: Setting = .{
    .device = bulb_ieee,
    .endpoint = 1,
    .transition = transition,
    .reserved = @splat(0),
  };
  const r = skep_set_reading(ctx, &setting, reading, value, std.math.maxInt(u64), &request);
  if (r != 0) return error.TestUnexpectedResult;
  return bulbAnswered(ctx);
}

fn bulbAnswered(ctx: *Context) ![]const u8 {
  const done = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(done);
  try testing.expectEqual(0, skep_event_get_error(done));
  try testing.expectEqual(0, skep_event_get_status(done));
  const sent = &ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1];
  return sent.bytes();
}

const thermostat_ieee = 0x6083dafffe239bc2;

/// The thermostat's attributes, in a constant: a list made in `simThermostat` would not outlive its
/// call.
const thermostat_attributes = [_]sim.Attribute{
  .{ .cluster = 0x0201, .id = 0x0000, .value = .signed(zcl.Type.int16, 2360) },
  .{ .cluster = 0x0201, .id = 0x0012, .value = .signed(zcl.Type.int16, 1900) },
  .{ .cluster = 0x0201, .id = 0x0015, .value = .signed(zcl.Type.int16, 400) },
  .{ .cluster = 0x0201, .id = 0x0016, .value = .signed(zcl.Type.int16, 3500) },
  .{ .cluster = 0x0201, .id = 0x001c, .value = .unsigned(zcl.Type.enum8, 4) },
  .{ .cluster = 0x0201, .id = 0x0029, .value = .unsigned(zcl.Type.bitmap16, 0) },
  .{ .cluster = 0x0001, .id = 0x0021, .value = .unsigned(zcl.Type.uint8, 198) },
};

/// A thermostat that no entry knows, with a battery, which refuses to report what it lacks.
fn simThermostat() sim.Device {
  return .{
    .ieee = thermostat_ieee,
    .nwk = 0x647f,
    .manufacturer = "Test",
    .model = "valve",
    .input_clusters = &.{ 0x0000, 0x0001, 0x0201 },
    .output_clusters = &.{},
    .reports_its_own_only = true,
    .attributes = &thermostat_attributes,
  };
}

/// Sets a reading of the thermostat, and returns the ZCL frame it got, once it answered.
fn setThermostat(ctx: *Context, reading: [*:0]const u8, value: f64) ![]const u8 {
  var request: u32 = 0;
  const setting: Setting = .{
    .device = thermostat_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  const r = skep_set_reading(ctx, &setting, reading, value, std.math.maxInt(u64), &request);
  if (r != 0) return error.TestUnexpectedResult;
  return bulbAnswered(ctx);
}

test "a thermostat no entry knows is set up and read as the ZCL says, and set by writes" {
  var devices = [_]sim.Device{ simThermostat() };
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  // The thermostat and the battery bound and reported; PIHeatingDemand, which it lacks, refused
  // without failing its setup.
  try testing.expectEqual(2, devices[0].binds);
  try testing.expectEqual(5, devices[0].configurations);

  // Its readings, what matters most first, the setpoint within its own limits.
  var sources: [16]ReadingSource = undefined;
  var count: usize = 0;
  try testing.expectEqual(
    0,
    skep_device_get_readings(ctx, thermostat_ieee, &sources, sources.len, &count),
  );
  try testing.expectEqualStrings("temperature", std.mem.span(sources[0].name));
  try testing.expectEqualStrings("heating_setpoint", std.mem.span(sources[1].name));
  try testing.expectEqual(1, sources[1].settable);
  try testing.expectEqual(4, sources[1].min);
  try testing.expectEqual(35, sources[1].max);
  try testing.expectEqualStrings("mode", std.mem.span(sources[2].name));
  try testing.expectEqualStrings("heating", std.mem.span(sources[3].name));
  try testing.expectEqual(0, sources[3].settable);

  // The names of the mode's values; a reading whose values are numbers has none.
  var values: [16]ReadingValue = undefined;
  try testing.expectEqual(
    0,
    skep_device_get_reading_values(ctx, thermostat_ieee, 1, "mode", &values, values.len, &count),
  );
  try testing.expectEqual(9, count);
  try testing.expectEqualStrings("heat", std.mem.span(values[3].name));
  try testing.expectEqual(4, values[3].value);
  try testing.expectEqual(
    0,
    skep_device_get_reading_values(
      ctx,
      thermostat_ieee,
      1,
      "heating_setpoint",
      &values,
      values.len,
      &count,
    ),
  );
  try testing.expectEqual(0, count);
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_reading_values(ctx, thermostat_ieee, 1, "level", &values, values.len, &count),
  );
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_reading_values(ctx, thermostat_ieee, 2, "mode", &values, values.len, &count),
  );

  // The setpoint and the mode, written: Write Attributes, 21.50 °C as 2150.
  const written = try setThermostat(ctx, "heating_setpoint", 21.5);
  try testing.expectEqual(zcl.Command.write_attributes, written[2]);
  try testing.expectEqualSlices(u8, &.{ 0x12, 0x00, zcl.Type.int16, 0x66, 0x08 }, written[3..]);
  const mode = try setThermostat(ctx, "mode", 1);
  try testing.expectEqualSlices(u8, &.{ 0x1c, 0x00, zcl.Type.enum8, 0x01 }, mode[3..]);
  const never = std.math.maxInt(u64);
  var request: u32 = 0;
  const setting: Setting = .{
    .device = thermostat_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  try testing.expectEqual(
    err(.RANGE),
    skep_set_reading(ctx, &setting, "heating_setpoint", 40, never, &request),
  );
  try testing.expectEqual(err(.RANGE), skep_set_reading(ctx, &setting, "mode", 2, never, &request));
  try testing.expectEqual(
    err(.OPNOTSUPP),
    skep_set_reading(ctx, &setting, "heating", 1, never, &request),
  );
}

const sonoff_definitions = @import("vendors/sonoff.zig").definitions;

/// The TRVZB's attributes, as it reported them when it joined.
const trvzb_attributes = [_]sim.Attribute{
  .{ .cluster = 0x0201, .id = 0x0000, .value = .signed(zcl.Type.int16, 2360) },
  .{ .cluster = 0x0201, .id = 0x0012, .value = .signed(zcl.Type.int16, 1900) },
  .{ .cluster = 0x0201, .id = 0x001c, .value = .unsigned(zcl.Type.enum8, 4) },
  .{ .cluster = 0x0201, .id = 0x0029, .value = .unsigned(zcl.Type.bitmap16, 0) },
  .{ .cluster = 0xfc11, .id = 0x6002, .value = .signed(zcl.Type.int16, 700) },
  .{ .cluster = 0xfc11, .id = 0x600b, .value = .unsigned(zcl.Type.uint8, 100) },
  .{ .cluster = 0xfc11, .id = 0x600e, .value = .unsigned(zcl.Type.uint8, 0) },
};

/// A device that updates its firmware, joined and interviewed: Sonoff's valve, in what matters.
fn updatable(devices: []sim.Device, f: *sim.Firmware) !*Context {
  devices[0] = .{
    .ieee = thermostat_ieee,
    .nwk = 0x647f,
    .manufacturer = "SONOFF",
    .manufacturer_code = 0x1286,
    .model = "TRVZB",
    .input_clusters = &.{ 0x0000, 0x0001, 0x0003, 0x0201 },
    .output_clusters = &.{ 0x000a, 0x0019 },
    .firmware = f,
  };
  const ctx = try simContext(&testing.allocator, devices);
  errdefer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  return ctx;
}

/// How an update ended: its error and the device's status, and how many times it said how far
/// it was, the last of which is kept.
const Ended = struct {
  error_code: c_int,
  status: u8,
  reports: usize = 0,
  done: u32 = 0,
  total: u32 = 0,
};

fn updateEnd(ctx: *Context, request: u32) !Ended {
  var ended: Ended = .{ .error_code = 0, .status = 0 };
  // Not every step of an update is told: a few may pass without an event.
  var quiet: usize = 0;
  for (0..1000) |_| {
    try testing.expectEqual(0, skep_advance(ctx, ctx.now));
    const event = skep_next_event(ctx) orelse {
      quiet += 1;
      if (quiet == 8) return error.TestExpectedDone;
      continue;
    };
    quiet = 0;
    defer skep_event_free(event);
    switch (event.type) {
      .update_progress => {
        try testing.expectEqual(request, skep_event_get_request(event));
        try testing.expectEqual(thermostat_ieee, skep_event_get_device(event));
        var done: u32 = 0;
        try testing.expectEqual(0, skep_event_get_progress(event, &done, &ended.total));
        // Further each time.
        try testing.expect(done > ended.done);
        ended.done = done;
        ended.reports += 1;
      },
      .request_done => {
        try testing.expectEqual(request, skep_event_get_request(event));
        var done: u32 = 0;
        try testing.expectEqual(err(.INVAL), skep_event_get_progress(event, &done, &done));
        ended.error_code = skep_event_get_error(event);
        ended.status = skep_event_get_status(event);
        return ended;
      },
      // What the device asks during its update is not the application's to hear.
      .command => return error.TestUnexpectedResult,
      else => {},
    }
  }
  return error.TestExpectedDone;
}

const no_deadline = std.math.maxInt(u64);

test "a device is given a firmware image, block by block, and says how far it is" {
  var file: [2048]u8 = undefined;
  const image = firmware.testHeader(&file, 0, &.{}, 1000);
  for (image[56..], 0..) |*b, i| {
    b.* = @truncate(i * 7);
  }
  var received: [2048]u8 = undefined;
  var f: sim.Firmware = .{ .version = 0x1404, .buffer = &received };
  var devices: [1]sim.Device = undefined;
  const ctx = try updatable(&devices, &f);
  defer skep_free(ctx);

  var request: u32 = 0;
  try testing.expectEqual(
    0,
    skep_update_firmware(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  // One at a time.
  var other: u32 = 0;
  try testing.expectEqual(
    err(.BUSY),
    skep_update_firmware(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &other),
  );
  // The image is libskep's copy from here on.
  const sent = try testing.allocator.dupe(u8, image);
  defer testing.allocator.free(sent);
  @memset(image, 0);

  const ended = try updateEnd(ctx, request);
  try testing.expectEqual(0, ended.error_code);
  try testing.expectEqual(0, ended.status);
  // The whole image, 50 bytes at a time, as the device asked.
  try testing.expectEqual(sent.len, f.size);
  try testing.expectEqualSlices(u8, sent, received[0..f.received]);
  try testing.expectEqual((sent.len + 49) / 50, f.blocks);
  try testing.expectEqual(f.blocks, ended.reports);
  try testing.expectEqual(sent.len, ended.done);
  try testing.expectEqual(sent.len, ended.total);
  // Told to install it now: it runs it.
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(0x1409, f.version);
  const last = ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1];
  try testing.expectEqualSlices(
    u8,
    &.{ 0x19, 0x43, 0x07, 0x86, 0x12, 0x07, 0x20, 0x09, 0x14, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0 },
    last.bytes(),
  );
  // Another may follow.
  try testing.expectEqual(
    0,
    skep_update_firmware(ctx, thermostat_ieee, sent.ptr, sent.len, 0, no_deadline, &other),
  );
  // Which the device, now as new, is not given.
  try testing.expectEqual(err(.ALREADY), (try updateEnd(ctx, other)).error_code);
  try testing.expectEqual(0x98, f.stopped.?);

  // Unless any version goes: the same again, and an older one over a newer.
  for ([_]u32{ 0x1409, 0x2000 }) |runs| {
    f.version = runs;
    f.stopped = null;
    f.blocks = 0;
    @memset(&received, 0);
    try testing.expectEqual(
      0,
      skep_update_firmware(ctx, thermostat_ieee, sent.ptr, sent.len, 1, no_deadline, &other),
    );
    const forced = try updateEnd(ctx, other);
    try testing.expectEqual(0, forced.error_code);
    try testing.expectEqual(0, forced.status);
    try testing.expectEqualSlices(u8, sent, received[0..f.received]);
    try testing.expectEqual(0, skep_advance(ctx, 0));
    try testing.expectEqual(0x1409, f.version);
  }
  // A flag libskep does not know is refused.
  try testing.expectEqual(
    err(.INVAL),
    skep_update_firmware(ctx, thermostat_ieee, sent.ptr, sent.len, 2, no_deadline, &other),
  );
}

test "a device that takes smaller blocks, or asks for pages, gets its image all the same" {
  var file: [1024]u8 = undefined;
  const image = firmware.testHeader(&file, 0, &.{}, 300);
  var received: [1024]u8 = undefined;
  var f: sim.Firmware = .{ .version = 1, .buffer = &received, .max_block = 32, .pages = true };
  var devices: [1]sim.Device = undefined;
  const ctx = try updatable(&devices, &f);
  defer skep_free(ctx);
  var request: u32 = 0;
  try testing.expectEqual(
    0,
    skep_update_firmware(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  const ended = try updateEnd(ctx, request);
  try testing.expectEqual(0, ended.error_code);
  try testing.expectEqualSlices(u8, image, received[0..f.received]);
  try testing.expectEqual((image.len + 31) / 32, f.blocks);
}

test "an image for another device, or that the device finds wrong, is not installed" {
  var file: [1024]u8 = undefined;
  // For hardware versions 1 to 4.
  const image = firmware.testHeader(&file, 0x04, &.{ 1, 0, 4, 0 }, 100);
  var received: [1024]u8 = undefined;
  var f: sim.Firmware = .{ .version = 1, .buffer = &received, .hardware = 5 };
  var devices: [1]sim.Device = undefined;
  const ctx = try updatable(&devices, &f);
  defer skep_free(ctx);
  var request: u32 = 0;

  const Case = struct {
    hardware: ?u16 = 3,
    image_type: u16 = 0x2007,
    code: u16 = 0x1286,
  };
  for ([_]Case{.{ .hardware = 5 }, .{ .image_type = 0x2008 }, .{ .code = 0x1287 }}) |case| {
    f.hardware = case.hardware;
    f.image_type = case.image_type;
    f.manufacturer_code = case.code;
    f.stopped = null;
    try testing.expectEqual(
      0,
      skep_update_firmware(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
    );
    const refused = try updateEnd(ctx, request);
    try testing.expectEqual(err(.NOEXEC), refused.error_code);
    try testing.expectEqual(0, refused.reports);
    try testing.expectEqual(0x98, f.stopped.?);
  }

  // Its own, which it finds wrong once it has it: INVALID_IMAGE, and it keeps what it runs.
  f = .{ .version = 1, .buffer = &received, .hardware = 3, .end_status = 0x96 };
  try testing.expectEqual(
    0,
    skep_update_firmware(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  const invalid = try updateEnd(ctx, request);
  try testing.expectEqual(0, invalid.error_code);
  try testing.expectEqual(0x96, invalid.status);
  try testing.expectEqual(image.len, invalid.done);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(1, f.version);
  // Answered with a Default Response, as any command.
  const last = ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1];
  try testing.expectEqualSlices(u8, &.{ 0x18, 0x43, 0x0b, 0x06, 0x00 }, last.bytes());
}

test "updates that cannot start are refused" {
  var file: [1024]u8 = undefined;
  const image = firmware.testHeader(&file, 0, &.{}, 100);
  var received: [1024]u8 = undefined;
  var f: sim.Firmware = .{ .version = 1, .buffer = &received };
  var devices: [1]sim.Device = undefined;
  const ctx = try updatable(&devices, &f);
  defer skep_free(ctx);
  var request: u32 = 0;
  const update = skep_update_firmware;
  try testing.expectEqual(
    err(.NODEV),
    update(ctx, 1, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(
    err(.INVAL),
    update(ctx, thermostat_ieee, null, 0, 0, no_deadline, &request),
  );
  try testing.expectEqual(
    err(.INVAL),
    update(ctx, thermostat_ieee, "not an image", 12, 0, no_deadline, &request),
  );
  try testing.expectEqual(
    err(.INVAL),
    update(ctx, thermostat_ieee, image.ptr, image.len - 1, 0, no_deadline, &request),
  );
  try testing.expectEqual(
    err(.FBIG),
    update(ctx, thermostat_ieee, image.ptr, firmware.max_image_size + 1, 0, no_deadline, &request),
  );
  // An image for one device, by its address: not this one.
  var named: [1024]u8 = undefined;
  const other = firmware.testHeader(&named, 0x02, &.{ 1, 2, 3, 4, 5, 6, 7, 8 }, 100);
  try testing.expectEqual(
    err(.NOEXEC),
    update(ctx, thermostat_ieee, other.ptr, other.len, 0, no_deadline, &request),
  );
  // A device without the cluster does not update this way.
  ctx.state.?.device(thermostat_ieee).?.endpoints[0].output_clusters[1] = 0x0006;
  try testing.expectEqual(
    err(.OPNOTSUPP),
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(null, ctx.update);
}

test "an update is canceled, times out, and ends with the network" {
  var file: [1024]u8 = undefined;
  const image = firmware.testHeader(&file, 0, &.{}, 100);
  var received: [1024]u8 = undefined;
  var f: sim.Firmware = .{ .version = 1, .buffer = &received };
  var devices: [1]sim.Device = undefined;
  const ctx = try updatable(&devices, &f);
  defer skep_free(ctx);
  var request: u32 = 0;
  const update = skep_update_firmware;
  const sim_driver = &ctx.driver.?.sim;

  // Canceled once the device was told: it asks which image, and there is none.
  try testing.expectEqual(
    0,
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(0, skep_cancel(ctx, request));
  try testing.expectEqual(err(.NOENT), skep_cancel(ctx, request));
  try testing.expectEqual(err(.CANCELED), (try updateEnd(ctx, request)).error_code);
  skep_event_free((try nextOfType(ctx, .command)) orelse return error.TestExpectedCommand);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(0x98, f.stopped.?);
  f.stopped = null;
  // A device that goes on with an image libskep no longer gives is told to stop, and that is
  // reported, as what devices ask by themselves is.
  f.offered = 0x1409;
  sim_driver.askBlock(&devices[0], &f);
  const asked = (try nextOfType(ctx, .command)) orelse return error.TestExpectedCommand;
  defer skep_event_free(asked);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(0x95, f.stopped.?);

  // A device that started, then asks nothing for an hour: given up.
  f = .{ .version = 1, .buffer = &received, .stalls = true };
  try testing.expectEqual(
    0,
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  for (0..6) |_| {
    try testing.expectEqual(0, skep_advance(ctx, 0));
    try testing.expectEqual(null, skep_next_event(ctx));
  }
  try testing.expectEqual(image.len, f.size);
  var deadline: u64 = 0;
  try testing.expectEqual(1, skep_next_deadline(ctx, &deadline));
  try testing.expectEqual(firmware.silence_time, deadline);
  try testing.expectEqual(0, skep_advance(ctx, firmware.silence_time - 1));
  try testing.expectEqual(null, skep_next_event(ctx));
  try testing.expectEqual(0, skep_advance(ctx, firmware.silence_time));
  try testing.expectEqual(err(.TIMEDOUT), (try updateEnd(ctx, request)).error_code);

  // One that is not there: it cannot be told.
  devices[0].silent = true;
  try testing.expectEqual(
    0,
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(err(.HOSTUNREACH), (try updateEnd(ctx, request)).error_code);
  // A sleepy one is told when it is next heard from, or not at all once the deadline passes.
  ctx.state.?.device(thermostat_ieee).?.node.?.rx_on_when_idle = false;
  const soon = ctx.now + 5000;
  try testing.expectEqual(0, update(ctx, thermostat_ieee, image.ptr, image.len, 0, soon, &request));
  try testing.expectEqual(0, skep_advance(ctx, soon - 1));
  try testing.expectEqual(null, skep_next_event(ctx));
  try testing.expectEqual(0, skep_advance(ctx, soon));
  try testing.expectEqual(err(.TIMEDOUT), (try updateEnd(ctx, request)).error_code);
  // Heard from, it is told, and updates.
  f = .{ .version = 1, .buffer = &received };
  try testing.expectEqual(
    0,
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(0, skep_advance(ctx, ctx.now));
  try testing.expectEqual(null, skep_next_event(ctx));
  devices[0].silent = false;
  sim_driver.report(&devices[0], 0x0201, &.{ 0x00, 0x00, 0x29, 0x34, 0x08 });
  try testing.expectEqual(0, (try updateEnd(ctx, request)).error_code);

  // The network stops: so does the update.
  f = .{ .version = 1, .buffer = &received, .stalls = true };
  try testing.expectEqual(
    0,
    update(ctx, thermostat_ieee, image.ptr, image.len, 0, no_deadline, &request),
  );
  try testing.expectEqual(0, skep_advance(ctx, ctx.now));
  try testing.expectEqual(0, skep_stop(ctx));
  try testing.expectEqual(err(.CANCELED), (try updateEnd(ctx, request)).error_code);
  try testing.expectEqual(null, ctx.update);
}

test "a Sonoff valve has Sonoff's settings, and its model's calibration range" {
  var devices = [_]sim.Device{.{
    .ieee = thermostat_ieee,
    .nwk = 0x647f,
    .manufacturer = "SONOFF",
    .manufacturer_code = 0x1286,
    .model = "TRVZB",
    .input_clusters = &.{ 0x0000, 0x0001, 0x0003, 0x0006, 0x0020, 0x0201, 0xfc57, 0xfc11 },
    .output_clusters = &.{ 0x000a, 0x0019 },
    .reports_its_own_only = true,
    .attributes = &trvzb_attributes,
  }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);

  var sources: [64]ReadingSource = undefined;
  var count: usize = 0;
  try testing.expectEqual(
    0,
    skep_device_get_readings(ctx, thermostat_ieee, &sources, sources.len, &count),
  );
  var sonoff: usize = 0;
  for (sources[0..count]) |source| {
    if (std.mem.eql(u8, std.mem.span(source.name), "temperature_calibration")) {
      try testing.expectEqual(-12.7, source.min);
      try testing.expectEqual(12.7, source.max);
    }
    if (source.cluster == 0xfc11) {
      sonoff += 1;
    }
  }
  try testing.expectEqual(sonoff_definitions.len, sonoff);

  var values: [4]ReadingValue = undefined;
  try testing.expectEqual(
    0,
    skep_device_get_reading_values(
      ctx,
      thermostat_ieee,
      1,
      "temperature_sensor",
      &values,
      values.len,
      &count,
    ),
  );
  try testing.expectEqualStrings("external", std.mem.span(values[1].name));
  // Another sensor's temperature, written to Sonoff's cluster: 21.3 °C as 2130.
  const written = try setThermostat(ctx, "external_temperature", 21.3);
  try testing.expectEqual(0xfc11, ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1].cluster);
  try testing.expectEqualSlices(u8, &.{ 0x0d, 0x60, zcl.Type.int16, 0x52, 0x08 }, written[3..]);
  _ = try setThermostat(ctx, "temperature_sensor", 1);
  const lock = try setThermostat(ctx, "child_lock", 1);
  try testing.expectEqualSlices(u8, &.{ 0x00, 0x00, zcl.Type.boolean, 0x01 }, lock[3..]);

  // Its model does not answer for its schedule: not asked, and nothing sent.
  const setting: Setting = .{
    .device = thermostat_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  var request: u32 = 0;
  const sent = ctx.driver.?.sim.sent_len;
  try testing.expectEqual(
    err(.OPNOTSUPP),
    skep_get_schedule(ctx, &setting, 0x02, std.math.maxInt(u64), &request),
  );
  try testing.expectEqual(sent, ctx.driver.?.sim.sent_len);
}

/// What the coordinator answered a device's read with: the payload of its last frame, checked to
/// be a Read Attributes Response of `cluster`.
fn readAnswered(ctx: *Context, dev: *const sim.Device, cluster: u16, ids: []const u16) ![]const u8 {
  // What it sent before: forgotten.
  ctx.driver.?.sim.sent_len = 0;
  ctx.driver.?.sim.read(dev, cluster, ids);
  for (0..8) |_| {
    if (skep_advance(ctx, ctx.now) != 0) return error.OutOfMemory;
    while (skep_next_event(ctx)) |e| {
      skep_event_free(e);
    }
  }
  const sim_driver = &ctx.driver.?.sim;
  if (sim_driver.sent_len == 0) return error.TestExpectedAnswer;
  const sent = &sim_driver.sent[sim_driver.sent_len - 1];
  try testing.expectEqual(cluster, sent.cluster);
  const bytes = sent.bytes();
  try testing.expectEqual(zcl.Command.read_attributes_response, bytes[2]);
  return bytes[3..];
}

test "devices read the time the application gives, from their model's epoch" {
  var devices = [_]sim.Device{
    simThermostat(),
    .{
      .ieee = 0x6083dafffe230000,
      .nwk = 0x6480,
      .manufacturer = "SONOFF",
      .manufacturer_code = 0x1286,
      .model = "TRVZB",
      .input_clusters = &.{ 0x0000, 0x0201 },
      .output_clusters = &.{ 0x000a },
    },
  };
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  ctx.driver.?.sim.device(.{ .ieee = 0x6083dafffe230000, .nwk = 0x6480, .kind = .joined });
  for (0..2) |_| {
    skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  }
  const time = zcl.AttributeId.time.time;
  const local = zcl.AttributeId.time.local_time;

  // No time given yet: none to give.
  try testing.expectEqualSlices(
    u8,
    &.{ 0x00, 0x00, zcl.Status.unsupported_attribute },
    try readAnswered(ctx, &devices[0], zcl.Cluster.time, &.{ time }),
  );

  // 2026-12-13 12:00:00 UTC, in Paris in winter: seconds since 2000, and since 1970 for the TRVZB.
  try testing.expectEqual(err(.INVAL), skep_set_time(ctx, 0, 0, ctx.now));
  try testing.expectEqual(0, skep_set_time(ctx, 1_796_904_000, 3600, ctx.now));
  var expected: [16]u8 = undefined;
  var w: std.Io.Writer = .fixed(&expected);
  for ([_]struct { u16, u8, u32 }{
    .{ time, zcl.Type.utc_time, 1_796_904_000 - 946_684_800 },
    .{ local, zcl.Type.uint32, 1_796_904_000 - 946_684_800 + 3600 },
  }) |a| {
    try w.writeInt(u16, a[0], .little);
    try w.writeAll(&.{ zcl.Status.success, a[1] });
    try w.writeInt(u32, a[2], .little);
  }
  try testing.expectEqualSlices(
    u8,
    w.buffered(),
    try readAnswered(ctx, &devices[0], zcl.Cluster.time, &.{ time, local }),
  );
  const trvzb = try readAnswered(ctx, &devices[1], zcl.Cluster.time, &.{ time });
  try testing.expectEqual(1_796_904_000, std.mem.readInt(u32, trvzb[4..8], .little));

  // A cluster the coordinator does not serve: nothing of it.
  try testing.expectEqualSlices(
    u8,
    &.{ 0x05, 0x00, zcl.Status.unsupported_attribute },
    try readAnswered(ctx, &devices[0], zcl.Cluster.basic, &.{ 0x0005 }),
  );
}

/// Monday, as the TRVZB sent it.
const monday = [_]u8{
  0x06,
  0x02,
  0x01,
  0x00,
  0x00,
  0x40,
  0x06,
  0xa4,
  0x01,
  0x6c,
  0x07,
  0x58,
  0x02,
  0x40,
  0x06,
  0x58,
  0x02,
  0x40,
  0x06,
  0xfc,
  0x03,
  0x6c,
  0x07,
  0x64,
  0x05,
  0x40,
  0x06,
};

test "a thermostat's weekly schedule is set, and asked a day at a time" {
  var devices = [_]sim.Device{ simThermostat() };
  devices[0].schedule = &monday;
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  const setting: Setting = .{
    .device = thermostat_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  const never = std.math.maxInt(u64);
  var request: u32 = 0;

  // Monday to Friday: 16 °C from midnight, 19.5 °C from 06:30.
  const week = [_]Transition{
    .{ .minute = 0, .heating_setpoint = 16 },
    .{ .minute = 390, .heating_setpoint = 19.5 },
  };
  try testing.expectEqual(
    0,
    skep_set_schedule(ctx, &setting, 0x3e, &week, week.len, never, &request),
  );
  const set = try bulbAnswered(ctx);
  try testing.expectEqualSlices(
    u8,
    &.{ 0x01, 0x02, 0x3e, 0x01, 0x00, 0x00, 0x40, 0x06, 0x86, 0x01, 0x9e, 0x07 },
    set[2..],
  );
  try testing.expectEqual(
    err(.INVAL),
    skep_set_schedule(ctx, &setting, 0, &week, week.len, never, &request),
  );
  try testing.expectEqual(
    err(.INVAL),
    skep_set_schedule(ctx, &setting, 0x3e, &week, 0, never, &request),
  );

  // Monday, asked: its six transitions.
  try testing.expectEqual(err(.INVAL), skep_get_schedule(ctx, &setting, 0x06, never, &request));
  try testing.expectEqual(0, skep_get_schedule(ctx, &setting, 0x02, never, &request));
  const done = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(done);
  try testing.expectEqual(0, skep_event_get_error(done));
  var days: u8 = 0;
  var transitions: [SKEP_MAX_TRANSITIONS]Transition = undefined;
  var count: usize = 0;
  try testing.expectEqual(
    0,
    skep_event_get_schedule(done, &days, &transitions, transitions.len, &count),
  );
  try testing.expectEqual(0x02, days);
  try testing.expectEqual(6, count);
  try testing.expectEqual(420, transitions[1].minute);
  try testing.expectEqual(19, transitions[1].heating_setpoint);

  // A device the network does not have.
  const other: Setting = .{
    .device = 0x1234,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  try testing.expectEqual(err(.NODEV), skep_get_schedule(ctx, &other, 0x02, never, &request));
}

test "what libskep learns of a thermostat's schedule is kept" {
  var devices = [_]sim.Device{ simThermostat() };
  devices[0].schedule = &monday;
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = thermostat_ieee, .nwk = 0x647f, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  const setting: Setting = .{
    .device = thermostat_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  const never = std.math.maxInt(u64);
  var request: u32 = 0;
  var transitions: [SKEP_MAX_TRANSITIONS]Transition = undefined;
  var count: usize = 0;
  var unix_time: i64 = -1;
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_schedule(
      ctx,
      thermostat_ieee,
      0x02,
      &transitions,
      transitions.len,
      &count,
      &unix_time,
    ),
  );

  // Set, Monday to Friday, before libskep knows the time.
  const weekdays = [_]Transition{
    .{ .minute = 0, .heating_setpoint = 16 },
    .{ .minute = 390, .heating_setpoint = 19.5 },
  };
  try testing.expectEqual(
    0,
    skep_set_schedule(ctx, &setting, 0x3e, &weekdays, weekdays.len, never, &request),
  );
  _ = try bulbAnswered(ctx);
  try testing.expectEqual(
    0,
    skep_device_get_schedule(
      ctx,
      thermostat_ieee,
      0x20,
      &transitions,
      transitions.len,
      &count,
      &unix_time,
    ),
  );
  try testing.expectEqual(2, count);
  try testing.expectEqual(19.5, transitions[1].heating_setpoint);
  try testing.expectEqual(0, unix_time);

  // Asked Monday: the thermostat's six transitions, in place of what was set, with the time.
  try testing.expectEqual(0, skep_set_time(ctx, 1_794_865_152, 3600, ctx.now));
  try testing.expectEqual(0, skep_get_schedule(ctx, &setting, 0x02, never, &request));
  skep_event_free((try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone);
  try testing.expectEqual(
    0,
    skep_device_get_schedule(ctx, thermostat_ieee, 0x02, &transitions, 1, &count, &unix_time),
  );
  try testing.expectEqual(6, count);
  try testing.expectEqual(16, transitions[0].heating_setpoint);
  try testing.expectEqual(1_794_865_152, unix_time);

  // Sent by itself: Monday, as Saturday.
  var saturday = monday;
  saturday[1] = 0x40;
  ctx.driver.?.sim.command(&devices[0], zcl.Cluster.thermostat, 0x00, &saturday);
  skep_event_free((try nextOfType(ctx, .command)) orelse return error.TestExpectedCommand);
  try testing.expectEqual(
    0,
    skep_device_get_schedule(ctx, thermostat_ieee, 0x40, null, 0, &count, &unix_time),
  );
  try testing.expectEqual(6, count);
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_schedule(ctx, thermostat_ieee, 0x01, null, 0, &count, &unix_time),
  );
  try testing.expectEqual(
    err(.INVAL),
    skep_device_get_schedule(ctx, thermostat_ieee, 0x41, null, 0, &count, &unix_time),
  );
  try testing.expectEqual(
    err(.NODEV),
    skep_device_get_schedule(ctx, 0x1234, 0x40, null, 0, &count, &unix_time),
  );
}

test "a bulb's readings and colour are set by its clusters' commands" {
  var devices = [_]sim.Device{ simBulb() };
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = bulb_ieee, .nwk = 0x6442, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);

  // Listed as settable.
  var sources: [16]readings.CSource = undefined;
  var count: usize = 0;
  try testing.expectEqual(
    0,
    skep_device_get_readings(ctx, bulb_ieee, &sources, sources.len, &count),
  );
  try testing.expectEqualStrings("on", std.mem.span(sources[0].name));
  try testing.expectEqual(1, sources[0].settable);
  // A yes or a no, which a level is not.
  try testing.expectEqual(1, sources[0].boolean);
  try testing.expectEqual(0, sources[1].boolean);
  try testing.expectEqualStrings("color_x", std.mem.span(sources[5].name));
  try testing.expectEqual(0, sources[5].settable);

  // Off; 50 % over 1 s; 2700 K; red.
  var frame = try setBulb(ctx, "on", 0, 0);
  try testing.expectEqualSlices(u8, &.{ 0x01, frame[1], 0x00 }, frame);
  frame = try setBulb(ctx, "level", 50, 1);
  try testing.expectEqualSlices(u8, &.{ 0x01, frame[1], 0x04, 127, 10, 0 }, frame);
  frame = try setBulb(ctx, "color_temperature", 2700, 0);
  try testing.expectEqualSlices(u8, &.{ 0x01, frame[1], 0x0a, 0x72, 0x01, 0, 0 }, frame);
  var request: u32 = 0;
  var setting: Setting = .{
    .device = bulb_ieee,
    .endpoint = 1,
    .transition = 0,
    .reserved = @splat(0),
  };
  try testing.expectEqual(
    0,
    skep_set_color(ctx, &setting, 0xff0000, std.math.maxInt(u64), &request),
  );
  frame = try bulbAnswered(ctx);
  try testing.expectEqualSlices(
    u8,
    &.{ 0x01, frame[1], 0x07, 0xdc, 0xa3, 0x79, 0x54, 0, 0 },
    frame,
  );

  // What cannot be set is refused at once.
  const never = std.math.maxInt(u64);
  try testing.expectEqual(
    err(.RANGE),
    skep_set_reading(ctx, &setting, "level", 150, never, &request),
  );
  // Warmer than the bulb goes: its range, read at setup, is 2203 to 7042 K.
  try testing.expectEqual(
    err(.RANGE),
    skep_set_reading(ctx, &setting, "color_temperature", 1000, never, &request),
  );
  try testing.expectEqualStrings("color_temperature", std.mem.span(sources[2].name));
  try testing.expectEqual(2203, @round(sources[2].min));
  try testing.expectEqual(7042, @round(sources[2].max));
  try testing.expectEqual(
    err(.NOENT),
    skep_set_reading(ctx, &setting, "power", 1, never, &request),
  );
  try testing.expectEqual(
    err(.OPNOTSUPP),
    skep_set_reading(ctx, &setting, "color_x", 0.5, never, &request),
  );
  try testing.expectEqual(err(.INVAL), skep_set_color(ctx, &setting, 0x000000, never, &request));
  setting.transition = -1;
  try testing.expectEqual(
    err(.INVAL),
    skep_set_reading(ctx, &setting, "level", 50, never, &request),
  );
  setting.transition = 0;
  setting.endpoint = 2;
  try testing.expectEqual(
    err(.NOENT),
    skep_set_reading(ctx, &setting, "level", 50, never, &request),
  );
  setting.endpoint = 1;
  setting.reserved[0] = 1;
  try testing.expectEqual(
    err(.INVAL),
    skep_set_reading(ctx, &setting, "level", 50, never, &request),
  );
  setting.reserved[0] = 0;
  setting.device = 1;
  try testing.expectEqual(err(.NODEV), skep_set_color(ctx, &setting, 0xff0000, never, &request));
}

test "a device that joins is interviewed, set up, and reports" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce, .rx_on_when_idle = false }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  const ready = (try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady;
  try testing.expectEqual(sensor_ieee, skep_event_get_device(ready));
  skep_event_free(ready);

  const d = ctx.state.?.device(sensor_ieee).?;
  try testing.expectEqual(State.Stage.ready, d.progress.stage);
  try testing.expectEqualStrings("3RTHS0224Z", d.model.?);
  try testing.expectEqualStrings("Third Reality, Inc", d.manufacturer.?);
  try testing.expectEqual(State.NodeType.end_device, d.node.?.type);
  try testing.expect(d.sleepy());
  try testing.expectEqual(1, d.endpoints.len);
  try testing.expect(d.endpoints[0].hasInput(0x0405));
  try testing.expectEqualSlices(u16, &.{ 0x0019 }, d.endpoints[0].output_clusters);
  // The steps of its entry: three bindings, three reporting configurations.
  try testing.expectEqual(3, devices[0].binds);
  try testing.expectEqual(3, devices[0].configurations);

  // MeasuredValue of the temperature: 22.43 °C.
  ctx.driver.?.sim.report(&devices[0], 0x0402, &.{ 0x00, 0x00, 0x29, 0xc3, 0x08 });
  const report = (try nextOfType(ctx, .attributes)) orelse return error.TestExpectedReport;
  defer skep_event_free(report);
  try testing.expectEqual(sensor_ieee, report.device);
  try testing.expectEqual(1, report.endpoint);
  try testing.expectEqual(0x0402, report.cluster);
  try testing.expectEqual(1, report.attribute_count);
  try testing.expectEqual(0x0000, report.attributes[0].id);
  try testing.expectEqual(2243, report.attributes[0].value.v.i);
  var reading: Event.CReading = undefined;
  try testing.expectEqual(0, skep_event_get_reading(report, 0, &reading));
  try testing.expectEqualStrings("temperature", std.mem.span(reading.name));
  try testing.expectEqualStrings("°C", std.mem.span(reading.unit));
  try testing.expectEqual(22.43, reading.value);
  try testing.expectEqual(0, reading.boolean);
  try testing.expectEqual(err(.INVAL), skep_event_get_reading(report, 1, &reading));

  // What it can be read for: its clusters' readings.
  var sources: [8]ReadingSource = undefined;
  var count: usize = 0;
  try testing.expectEqual(
    0,
    skep_device_get_readings(ctx, sensor_ieee, &sources, sources.len, &count),
  );
  try testing.expectEqual(4, count);
  try testing.expectEqualStrings("temperature", std.mem.span(sources[0].name));
  try testing.expectEqualStrings("battery_voltage", std.mem.span(sources[3].name));
}

test "a sleepy device is sent to at once, and waits once it does not pick a frame up" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce, .rx_on_when_idle = false }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  const target: requests.Target = .{
    .device = sensor_ieee,
    .endpoint = 1,
    .cluster = 0x0402,
    .manufacturer_code = 0,
    .reserved = @splat(0),
  };
  const ids = [_]u16{ 0x0000 };
  var request: u32 = 0;

  // Long after it was last heard from: sent at once, for its parent to hold until it polls.
  ctx.now += 3600 * 1000;
  try testing.expectEqual(
    0,
    skep_read_attributes(ctx, &target, &ids, ids.len, std.math.maxInt(u64), &request),
  );
  const answered = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  try testing.expectEqual(0, skep_event_get_error(answered));
  skep_event_free(answered);

  // Asleep longer than its parent holds a frame: not picked up, so the request waits until the
  // device is heard from, rather than failing.
  devices[0].silent = true;
  try testing.expectEqual(
    0,
    skep_read_attributes(ctx, &target, &ids, ids.len, std.math.maxInt(u64), &request),
  );
  try testing.expectEqual(null, try nextOfType(ctx, .request_done));
  devices[0].silent = false;
  ctx.driver.?.sim.report(&devices[0], 0x0402, &.{ 0x00, 0x00, 0x29, 0xc3, 0x08 });
  const done = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(done);
  try testing.expectEqual(request, skep_event_get_request(done));
  try testing.expectEqual(0, skep_event_get_error(done));
}

test "a device that falls silent is set up further when it is next heard from" {
  var devices = [_]sim.Device{.{
    .ieee = sensor_ieee,
    .nwk = 0x1bce,
    .rx_on_when_idle = false,
    .silent = true,
  }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  // Asleep: its interview waits, and nothing more is sent to it.
  try testing.expectEqual(null, try nextOfType(ctx, .device_ready));
  const sent = ctx.driver.?.sim.sent_len;
  try testing.expectEqual(null, try nextOfType(ctx, .device_ready));
  try testing.expectEqual(sent, ctx.driver.?.sim.sent_len);
  try testing.expectEqual(State.Stage.node, ctx.state.?.device(sensor_ieee).?.progress.stage);
  // It wakes up, and reports: the interview goes on.
  devices[0].silent = false;
  ctx.driver.?.sim.report(&devices[0], 0x0402, &.{ 0x00, 0x00, 0x29, 0xc3, 0x08 });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
}

test "a device that refuses a step of its setup has failed" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce, .bind_status = 0x8c }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  const failed = (try nextOfType(ctx, .device_setup_failed)) orelse
    return error.TestExpectedFailure;
  defer skep_event_free(failed);
  try testing.expectEqual(0, skep_event_get_error(failed));
  try testing.expectEqual(0x8c, skep_event_get_status(failed));
  try testing.expectEqual(State.Stage.failed, ctx.state.?.device(sensor_ieee).?.progress.stage);
  // And goes no further.
  try testing.expectEqual(null, try nextOfType(ctx, .device_ready));
}

test "devices are described, and requests reach them" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);

  var count: usize = 0;
  try testing.expectEqual(0, skep_get_devices(ctx, null, 0, &count));
  try testing.expectEqual(1, count);
  var ieee: [1]u64 = undefined;
  try testing.expectEqual(0, skep_get_devices(ctx, &ieee, 1, &count));
  try testing.expectEqual(sensor_ieee, ieee[0]);
  var node_type: c_int = 0;
  var code: u16 = 0;
  var rx_on: c_int = 0;
  try testing.expectEqual(0, skep_device_get_node(ctx, sensor_ieee, &node_type, &code, &rx_on));
  try testing.expectEqual(1, node_type);
  try testing.expectEqual(0x1407, code);
  try testing.expectEqual(1, rx_on);
  try testing.expectEqual(err(.NODEV), skep_device_get_node(ctx, 1, &node_type, &code, &rx_on));
  var address: u16 = 0;
  try testing.expectEqual(0, skep_device_get_short_address(ctx, sensor_ieee, &address));
  try testing.expectEqual(0x1bce, address);
  // Cut short, and NUL-terminated.
  var model: [8]u8 = undefined;
  try testing.expectEqual(10, skep_device_get_model(ctx, sensor_ieee, &model, model.len));
  try testing.expectEqualStrings("3RTHS02", std.mem.sliceTo(&model, 0));
  var endpoints: [4]u8 = undefined;
  try testing.expectEqual(
    0,
    skep_device_get_endpoints(ctx, sensor_ieee, &endpoints, endpoints.len, &count),
  );
  try testing.expectEqualSlices(u8, &.{ 1 }, endpoints[0..count]);
  var clusters: [8]u16 = undefined;
  try testing.expectEqual(
    0,
    skep_device_get_clusters(ctx, sensor_ieee, 1, 0, &clusters, clusters.len, &count),
  );
  try testing.expectEqual(5, count);
  try testing.expectEqual(
    0,
    skep_device_get_clusters(ctx, sensor_ieee, 1, 1, &clusters, clusters.len, &count),
  );
  try testing.expectEqualSlices(u16, &.{ 0x0019 }, clusters[0..count]);
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_clusters(ctx, sensor_ieee, 2, 0, &clusters, 0, &count),
  );
  var profile: u16 = 0;
  var device_type: u16 = 0;
  try testing.expectEqual(0, skep_device_get_endpoint(ctx, sensor_ieee, 1, &profile, &device_type));
  try testing.expectEqual(0x0104, profile);
  try testing.expectEqual(0x0302, device_type);
  try testing.expectEqual(
    err(.NOENT),
    skep_device_get_endpoint(ctx, sensor_ieee, 2, &profile, &device_type),
  );
  var setup_state: c_int = -1;
  try testing.expectEqual(0, skep_device_get_setup(ctx, sensor_ieee, &setup_state));
  try testing.expectEqual(1, setup_state);
  try testing.expectEqual(err(.NODEV), skep_device_get_setup(ctx, 1, &setup_state));

  // Its model, its manufacturer, and an attribute it does not have.
  var target = std.mem.zeroes(requests.Target);
  target.device = sensor_ieee;
  target.endpoint = 1;
  target.cluster = 0x0000;
  var request: u32 = 0;
  const ids = [_]u16{ 0x0005, 0x0004, 0x0007 };
  try testing.expectEqual(
    0,
    skep_read_attributes(ctx, &target, &ids, ids.len, std.math.maxInt(u64), &request),
  );
  const read = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(read);
  try testing.expectEqual(request, skep_event_get_request(read));
  try testing.expectEqual(3, skep_event_get_attribute_count(read));
  var attribute: Event.Attribute = undefined;
  try testing.expectEqual(0, skep_event_get_attribute(read, 0, &attribute));
  try testing.expectEqualStrings("3RTHS0224Z", attribute.value.bytesOf());
  try testing.expectEqual(0, skep_event_get_attribute(read, 2, &attribute));
  try testing.expectEqual(0x86, attribute.status);
  try testing.expectEqual(err(.INVAL), skep_event_get_attribute(read, 3, &attribute));

  // Writes, reporting and bindings answer with a status for each attribute, or one for all.
  target.cluster = 0x0402;
  const writes = [_]Event.Attribute{.{ .id = 0x0010, .status = 0, .value = .unsigned(0x20, 5) }};
  try testing.expectEqual(
    0,
    skep_write_attributes(ctx, &target, &writes, writes.len, std.math.maxInt(u64), &request),
  );
  const written = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(written);
  try testing.expectEqual(1, skep_event_get_attribute_count(written));
  try testing.expectEqual(0, written.attributes[0].status);
  const reporting = [_]requests.Reporting{.{
    .attribute = 0x0000,
    .type = 0x29,
    .min_interval = 30,
    .max_interval = 600,
    .change = .signed(0x29, 50),
    .reserved = @splat(0),
  }};
  try testing.expectEqual(
    0,
    skep_configure_reporting(
      ctx,
      &target,
      &reporting,
      reporting.len,
      std.math.maxInt(u64),
      &request,
    ),
  );
  skep_event_free((try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone);
  try testing.expectEqual(4, devices[0].configurations);
  try testing.expectEqual(0, skep_bind(ctx, &target, std.math.maxInt(u64), &request));
  const bound = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(bound);
  try testing.expectEqual(0, skep_event_get_status(bound));
  try testing.expectEqual(4, devices[0].binds);
  // A command: Identify for 5 s.
  target.cluster = 0x0003;
  const arguments = [_]zcl.Value{ .unsigned(0x21, 5) };
  try testing.expectEqual(
    0,
    skep_send_command(
      ctx,
      &target,
      0x00,
      &arguments,
      arguments.len,
      std.math.maxInt(u64),
      &request,
    ),
  );
  const identified = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(identified);
  try testing.expectEqual(0, skep_event_get_status(identified));
  const sent = ctx.driver.?.sim.sent[ctx.driver.?.sim.sent_len - 1];
  try testing.expectEqualSlices(u8, &.{ 0x01, sent.payload[1], 0x00, 0x05, 0x00 }, sent.bytes());

  // Bad requests are refused at once.
  target.reserved[0] = 1;
  try testing.expectEqual(err(.INVAL), skep_bind(ctx, &target, std.math.maxInt(u64), &request));
  target.reserved[0] = 0;
  target.device = 1;
  try testing.expectEqual(err(.NODEV), skep_bind(ctx, &target, std.math.maxInt(u64), &request));
  target.device = sensor_ieee;
  const too_big = [_]zcl.Value{ .unsigned(0x20, 256) };
  try testing.expectEqual(
    err(.INVAL),
    skep_send_command(ctx, &target, 0x00, &too_big, 1, std.math.maxInt(u64), &request),
  );

  // Asleep: requests wait, until they are canceled or their deadline passes.
  devices[0].silent = true;
  ctx.state.?.device(sensor_ieee).?.node.?.rx_on_when_idle = false;
  try testing.expectEqual(0, skep_bind(ctx, &target, std.math.maxInt(u64), &request));
  var later: u32 = 0;
  try testing.expectEqual(0, skep_bind(ctx, &target, 5000, &later));
  try testing.expectEqual(null, try nextOfType(ctx, .request_done));
  try testing.expectEqual(0, skep_cancel(ctx, request));
  try testing.expectEqual(err(.NOENT), skep_cancel(ctx, request));
  const canceled = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(canceled);
  try testing.expectEqual(err(.CANCELED), skep_event_get_error(canceled));
  try testing.expectEqual(0, skep_advance(ctx, 5000));
  const late = skep_next_event(ctx) orelse return error.TestExpectedDone;
  defer skep_event_free(late);
  try testing.expectEqual(later, skep_event_get_request(late));
  try testing.expectEqual(err(.TIMEDOUT), skep_event_get_error(late));
  // A newer write of the same attributes replaces a waiting one.
  var first: u32 = 0;
  try testing.expectEqual(
    0,
    skep_write_attributes(ctx, &target, &writes, writes.len, std.math.maxInt(u64), &first),
  );
  try testing.expectEqual(
    0,
    skep_write_attributes(ctx, &target, &writes, writes.len, std.math.maxInt(u64), &request),
  );
  const replaced = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(replaced);
  try testing.expectEqual(first, skep_event_get_request(replaced));
  try testing.expectEqual(err(.CANCELED), skep_event_get_error(replaced));
  try testing.expectEqual(0, skep_cancel(ctx, request));
  skep_event_free((try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone);

  // Set up again from the start once awake.
  devices[0].silent = false;
  try testing.expectEqual(0, skep_setup_device(ctx, sensor_ieee));
  ctx.driver.?.sim.report(&devices[0], 0x0402, &.{ 0x00, 0x00, 0x29, 0xc3, 0x08 });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);

  // Removed: asked to leave, then forgotten.
  try testing.expectEqual(0, skep_remove_device(ctx, sensor_ieee, std.math.maxInt(u64), &request));
  const left = (try nextOfType(ctx, .device_left)) orelse return error.TestExpectedLeft;
  defer skep_event_free(left);
  try testing.expectEqual(sensor_ieee, skep_event_get_device(left));
  try testing.expectEqual(1, skep_event_get_removed(left));
  try testing.expectEqual(0, skep_get_devices(ctx, null, 0, &count));
  try testing.expectEqual(0, count);
}

test "a device asked to leave is forgotten even if it does not answer" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  // Gone: it picks nothing up.
  devices[0].silent = true;
  var request: u32 = 0;
  try testing.expectEqual(0, skep_remove_device(ctx, sensor_ieee, std.math.maxInt(u64), &request));
  const done = (try nextOfType(ctx, .request_done)) orelse return error.TestExpectedDone;
  defer skep_event_free(done);
  try testing.expectEqual(err(.HOSTUNREACH), skep_event_get_error(done));
  skep_event_free((try nextOfType(ctx, .device_left)) orelse return error.TestExpectedLeft);
  var count: usize = 1;
  try testing.expectEqual(0, skep_get_devices(ctx, null, 0, &count));
  try testing.expectEqual(0, count);
}

test "broadcast, the network key goes to every device at once, then is switched to" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  while (skep_next_event(ctx)) |event| {
    skep_event_free(event);
  }
  var request: u32 = 0;
  try testing.expectEqual(err(.INVAL), skep_rotate_network_key(ctx, 7, &request));
  // No device needed: the key goes out encrypted with the current one.
  const old = ctx.state.?.network_key;
  try testing.expectEqual(0, skep_rotate_network_key(ctx, 0, &request));
  try testing.expectEqual(null, try nextEventType(ctx));
  try testing.expectEqual(1, ctx.driver.?.sim.keys_broadcast);
  try testing.expectEqual(0, ctx.driver.?.sim.keys_sent);
  try testing.expectEqual(0, skep_advance(ctx, Context.key_switch_delay));
  skep_event_free((try nextOfType(ctx, .state_changed)).?);
  const done = skep_next_event(ctx).?;
  defer skep_event_free(done);
  try testing.expectEqual(0, skep_event_get_error(done));
  try testing.expect(!std.mem.eql(u8, &old, &ctx.state.?.network_key));
}

test "a key switch is judged by the key the dongle holds, not by its answer" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  _ = try startedOrigin(ctx);
  while (skep_next_event(ctx)) |event| {
    skep_event_free(event);
  }
  const sim_driver = &ctx.driver.?.sim;
  // Says it refused, and switched, as EmberZNet 6.10.3 did.
  sim_driver.refuse_switch = true;
  var request: u32 = 0;
  try testing.expectEqual(0, skep_rotate_network_key(ctx, 0, &request));
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(0, skep_advance(ctx, Context.key_switch_delay));
  skep_event_free((try nextOfType(ctx, .state_changed)).?);
  const done = skep_next_event(ctx).?;
  skep_event_free(done);
  try testing.expectEqual(sim_driver.network.?.security.network_key, ctx.state.?.network_key);
  // Says it refused, and did not switch: the rotation failed, and the state keeps its key.
  const key = ctx.state.?.network_key;
  try testing.expectEqual(0, skep_rotate_network_key(ctx, 0, &request));
  try testing.expectEqual(0, skep_advance(ctx, Context.key_switch_delay));
  sim_driver.next_key = null;
  try testing.expectEqual(0, skep_advance(ctx, 2 * Context.key_switch_delay));
  const failed = (try nextOfType(ctx, .request_done)).?;
  defer skep_event_free(failed);
  try testing.expectEqual(err(.IO), skep_event_get_error(failed));
  try testing.expectEqual(key, ctx.state.?.network_key);
}

test "per device, the network key is sent to each device, then switched to" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  var request: u32 = 0;
  // No device to send it to, from which the dongle learns it too.
  try testing.expectEqual(err(.NODEV), skep_rotate_network_key(ctx, 1, &request));
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  while (skep_next_event(ctx)) |event| {
    skep_event_free(event);
  }
  const old = ctx.state.?.network_key;
  const sequence = ctx.state.?.network_key_sequence_number;
  try testing.expectEqual(0, skep_rotate_network_key(ctx, 1, &request));
  var second: u32 = 0;
  try testing.expectEqual(err(.NOBUFS), skep_rotate_network_key(ctx, 1, &second));
  // Sent to the device, then the switch waits for sleepy ones to collect it.
  try testing.expectEqual(null, try nextEventType(ctx));
  try testing.expectEqual(1, ctx.driver.?.sim.keys_sent);
  var deadline: u64 = 0;
  try testing.expectEqual(1, skep_next_deadline(ctx, &deadline));
  try testing.expectEqual(Context.key_switch_delay, deadline);
  try testing.expectEqual(0, skep_advance(ctx, deadline - 1));
  try testing.expectEqual(old, ctx.driver.?.sim.network.?.security.network_key);
  try testing.expectEqual(0, skep_advance(ctx, deadline));
  const changed = (try nextOfType(ctx, .state_changed)) orelse return error.TestExpectedState;
  skep_event_free(changed);
  const done = skep_next_event(ctx).?;
  defer skep_event_free(done);
  try testing.expectEqual(request, skep_event_get_request(done));
  try testing.expectEqual(0, skep_event_get_error(done));
  const s = &ctx.state.?;
  try testing.expect(!std.mem.eql(u8, &old, &s.network_key));
  try testing.expectEqual(ctx.driver.?.sim.network.?.security.network_key, s.network_key);
  try testing.expectEqual(sequence +% 1, s.network_key_sequence_number);
  // A refresh after it is taken: the dongle holds the state's key.
  try testing.expectEqual(0, skep_refresh_state(ctx, &request));
  const refreshed = (try nextOfType(ctx, .request_done)).?;
  defer skep_event_free(refreshed);
  try testing.expectEqual(0, skep_event_get_error(refreshed));
}

test "libskep keeps so many endpoints of a device" {
  // Without a battery, which the ZCL would set up on each endpoint.
  var devices = [_]sim.Device{.{
    .ieee = sensor_ieee,
    .nwk = 0x1bce,
    .endpoints = 40,
    .input_clusters = &.{ 0x0000, 0x0402 },
  }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "log-level", "warning"));
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  const logged = (try nextOfType(ctx, .log)) orelse return error.TestExpectedLog;
  defer skep_event_free(logged);
  try testing.expect(std.mem.indexOf(u8, std.mem.span(logged.log()), "40 endpoints") != null);
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  const d = ctx.state.?.device(sensor_ieee).?;
  try testing.expectEqual(State.max_endpoints, d.endpoints.len);
  try testing.expectEqual(State.max_endpoints, d.endpoints[State.max_endpoints - 1].id);
}

test "time near the end of the application's clock does not overflow" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  const late = std.math.maxInt(u64) - 10;
  try testing.expectEqual(0, skep_advance(ctx, late));
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  for (0..20) |_| {
    try testing.expectEqual(0, skep_advance(ctx, late));
    while (skep_next_event(ctx)) |event| {
      skep_event_free(event);
    }
  }
  var deadline: u64 = 0;
  _ = skep_next_deadline(ctx, &deadline);
}

test "an application that says it wrote more than it was given is not a crash" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "ezsp"));
  try testing.expectEqual(0, skep_start(ctx));
  var data: [*]const u8 = undefined;
  try testing.expect(skep_output(ctx, &data) > 0);
  skep_output_done(ctx, 1 << 20, 0);
  try testing.expectEqual(0, skep_output(ctx, &data));
}

test "a device that asks for answers faster than it gets them goes without some" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  const sim_driver = &ctx.driver.?.sim;
  // Reports asking for a Default Response, in one burst.
  for (0..10) |i| {
    var report: driver_layer.Frame = .{
      .address = 0x1bce,
      .profile = 0x0104,
      .cluster = 0x0006,
      .source_endpoint = 1,
      .destination_endpoint = 1,
    };
    report.setPayload(&.{ 0x08, @intCast(i), 0x0a, 0x00, 0x00, 0x10, 0x01 });
    sim_driver.receive(report);
  }
  try testing.expectEqual(0, skep_advance(ctx, 0));
  while (skep_next_event(ctx)) |event| {
    skep_event_free(event);
  }
  // The first, sent at once, and one waiting behind it: the rest go unanswered.
  var replies: usize = 0;
  for (ctx.exchanges.list.items) |e| {
    if (e.device == sensor_ieee and e.purpose == .reply) {
      replies += 1;
    }
  }
  try testing.expect(replies <= 2);
}

test "libskep answers devices on the coordinator's behalf" {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&testing.allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  skep_event_free((try nextOfType(ctx, .device_ready)) orelse return error.TestExpectedReady);
  // The state, which the setup changed, after the step that made the device ready.
  skep_event_free((try nextOfType(ctx, .state_changed)) orelse return error.TestExpectedState);
  const sim_driver = &ctx.driver.?.sim;

  // A firmware update query, as the plug asks: no image, and the query reported.
  var query: driver_layer.Frame = .{
    .address = 0x1bce,
    .profile = 0x0104,
    .cluster = 0x0019,
    .source_endpoint = 1,
    .destination_endpoint = 1,
  };
  query.setPayload(&.{ 0x01, 0xb8, 0x01, 0x00, 0x33, 0x12, 0xa6, 0xd3, 0x58, 0x30, 0x01, 0x10 });
  sim_driver.receive(query);
  const asked = (try nextOfType(ctx, .command)) orelse return error.TestExpectedCommand;
  try testing.expectEqual(0x0019, skep_event_get_cluster(asked));
  try testing.expectEqual(0x01, skep_event_get_command(asked));
  skep_event_free(asked);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  var answer = sim_driver.sent[sim_driver.sent_len - 1];
  try testing.expectEqual(0x0019, answer.cluster);
  try testing.expectEqualSlices(u8, &.{ 0x19, 0xb8, 0x02, 0x98 }, answer.bytes());

  // A report that asks for a Default Response, as the plug's do: answered, and reported.
  var report: driver_layer.Frame = .{
    .address = 0x1bce,
    .profile = 0x0104,
    .cluster = 0x0006,
    .source_endpoint = 1,
    .destination_endpoint = 1,
  };
  report.setPayload(&.{ 0x08, 0xd9, 0x0a, 0x00, 0x00, 0x10, 0x01 });
  sim_driver.receive(report);
  const attributes = (try nextOfType(ctx, .attributes)) orelse return error.TestExpectedReport;
  defer skep_event_free(attributes);
  try testing.expectEqual(1, attributes.attributes[0].value.v.u);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  answer = sim_driver.sent[sim_driver.sent_len - 1];
  try testing.expectEqualSlices(u8, &.{ 0x10, 0xd9, 0x0b, 0x0a, 0x00 }, answer.bytes());

  // The same, broadcast: reported, but not answered.
  const sent = sim_driver.sent_len;
  report.broadcast = true;
  sim_driver.receive(report);
  skep_event_free((try nextOfType(ctx, .attributes)) orelse return error.TestExpectedReport);
  try testing.expectEqual(0, skep_advance(ctx, 0));
  try testing.expectEqual(sent, sim_driver.sent_len);
}

/// A device joins and is interviewed, every allocation failing in turn.
fn interviewOnce(allocator: std.mem.Allocator) !void {
  var devices = [_]sim.Device{.{ .ieee = sensor_ieee, .nwk = 0x1bce }};
  const ctx = try simContext(&allocator, &devices);
  defer skep_free(ctx);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = sensor_ieee, .nwk = 0x1bce, .kind = .joined });
  for (0..60) |_| {
    _ = skep_advance(ctx, 0);
    while (skep_next_event(ctx)) |event| {
      skep_event_free(event);
    }
  }
}

test "running out of memory during an interview leaks nothing" {
  var i: usize = 0;
  while (true) : (i += 1) {
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = i });
    interviewOnce(failing.allocator()) catch {};
    if (!failing.has_induced_failure) break;
  }
}

test "stopping ends pending requests" {
  const ctx = try testContext(&testing.allocator);
  defer skep_free(ctx);
  try testing.expectEqual(0, skep_set_option(ctx, "driver", "sim"));
  try testing.expectEqual(@backingInt(Event.Origin.formed), try startedOrigin(ctx));
  var request: u32 = 0;
  try testing.expectEqual(0, skep_permit_join(ctx, 60, &request));
  var refresh: u32 = 0;
  try testing.expectEqual(0, skep_refresh_state(ctx, &refresh));
  // Gone before the driver reported anything.
  while (skep_next_event(ctx)) |event| {
    skep_event_free(event);
  }
  skep_link_lost(ctx);
  for ([_]u32{ request, refresh }) |id| {
    const done = skep_next_event(ctx).?;
    defer skep_event_free(done);
    try testing.expectEqual(id, skep_event_get_request(done));
    try testing.expectEqual(err(.CANCELED), skep_event_get_error(done));
  }
  const stopped = skep_next_event(ctx).?;
  defer skep_event_free(stopped);
  try testing.expectEqual(err(.NOTCONN), skep_event_get_error(stopped));
}

/// Starting, running and stopping with the sim driver, then moving the network to another
/// simulated dongle, every allocation failing in turn.
fn startAndStop(allocator: std.mem.Allocator) !void {
  const ctx = try testContext(&allocator);
  defer skep_free(ctx);
  if (skep_set_option(ctx, "driver", "sim") != 0) return error.TestUnexpectedResult;
  ctx.sim_dongle.network = sim.testNetwork(.{ .channel = 15, .pan_id = 1, .extended_pan_id = 1 });
  if (skep_start(ctx) != 0) return error.TestUnexpectedResult;
  try waitFor(ctx, .started);
  try openWindow(ctx);
  ctx.driver.?.sim.device(.{ .ieee = 0x00124b0012345678, .nwk = 0x1234, .kind = .joined });
  try waitFor(ctx, .device_joined);
  if (skep_stop(ctx) != 0) return error.OutOfMemory;
  try waitFor(ctx, .stopped);

  var len: usize = 0;
  _ = skep_export_state(ctx, null, 0, &len);
  const saved = try allocator.alloc(u8, len);
  defer allocator.free(saved);
  if (skep_export_state(ctx, saved.ptr, saved.len, &len) != 0) return error.TestUnexpectedResult;
  const new = try testContext(&allocator);
  defer skep_free(new);
  if (skep_set_option(new, "driver", "sim") != 0) return error.TestUnexpectedResult;
  const imported = skep_import_state(new, saved.ptr, saved.len);
  if (imported == err(.NOMEM)) return error.OutOfMemory;
  if (imported != 0) return error.TestUnexpectedResult;
  if (skep_start(new) != 0) return error.TestUnexpectedResult;
  try waitFor(new, .started);
  if (new.state.?.devices.items.len != 1) return error.TestUnexpectedResult;
}

/// Runs the loop until an event of type `wanted`.
fn waitFor(ctx: *Context, wanted: Event.Type) !void {
  for (0..10) |_| {
    const event_type = try nextEventType(ctx) orelse continue;
    if (event_type == @backingInt(wanted)) return;
  }
  return error.TestExpectedEvent;
}

test "running out of memory loses nothing" {
  try testing.checkAllAllocationFailures(testing.allocator, startAndStop, .{});
}

test {
  _ = @import("allocator.zig");
  _ = @import("Context.zig");
  _ = @import("Event.zig");
  _ = @import("State.zig");
  _ = @import("zcl.zig");
  _ = @import("zdo.zig");
  _ = @import("devices.zig");
  _ = @import("exchange.zig");
  _ = @import("requests.zig");
  _ = @import("setup.zig");
  _ = @import("abi_test.zig");
  _ = @import("readings.zig");
  _ = @import("profile.zig");
  _ = @import("vendors.zig");
  _ = @import("vendors/sonoff.zig");
  _ = @import("firmware.zig");
  _ = @import("clock.zig");
  _ = @import("schedule.zig");
  _ = @import("driver/driver.zig");
  _ = @import("driver/ezsp/ezsp.zig");
  _ = @import("ezsp_fuzz.zig");
  std.testing.refAllDecls(@This());
}
