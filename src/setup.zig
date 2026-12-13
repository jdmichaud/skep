//! Interviewing a device, then setting it up: libskep asks its node descriptor, its endpoints and
//! their simple descriptors, its manufacturer and model, a light's range of colour temperatures,
//! then takes the steps its entry in devices.zig lists, binding clusters and configuring their
//! reporting.
//!
//! Each step is an exchange, and what it learns is kept in the state with the device's progress,
//! so that a device that falls asleep half-way, or a restart, takes the setup up where it was. A
//! device that refuses a step has failed: libskep reports it, and goes no further until
//! `skep_setup_device` starts again.

const std = @import("std");
const Context = @import("Context.zig");
const State = @import("State.zig");
const readings = @import("readings.zig");
const driver_layer = @import("driver/driver.zig");
const devices = @import("devices.zig");
const Profile = @import("profile.zig");
const exchange = @import("exchange.zig");
const zcl = @import("zcl.zig");
const zdo = @import("zdo.zig");

/// Queues the next step of a device's interview or setup, unless one is queued, or it is done.
pub fn next(ctx: *Context, d: *State.Device) void {
  if (d.progress.stage == .ready or d.progress.stage == .failed) return;
  if (ctx.exchanges.has(d.ieee, .setup)) return;
  // Out of memory: taken up again when the device is next heard from.
  queue(ctx, d) catch {};
}

fn setupOf(ieee: u64, e: *const exchange.Exchange) bool {
  return e.device == ieee and e.purpose == .setup;
}

/// Starts a device's interview and setup again from the start, forgetting what it learnt.
pub fn restart(ctx: *Context, d: *State.Device) void {
  while (ctx.exchanges.take(d.ieee, setupOf)) |_| {}
  d.deinit(ctx.gpa);
  ctx.stateChanged();
  next(ctx, d);
}

fn queue(ctx: *Context, d: *State.Device) error{ OutOfMemory }!void {
  const nwk = d.nwk orelse return;
  const step = d.progress.step;
  const built: exchange.Built, const is_zdo = switch (d.progress.stage) {
    .node => blk: {
      var out: [3]u8 = undefined;
      break :blk .{
        exchange.zdoFrame(
          ctx,
          zdo.Cluster.node_descriptor_request,
          zdo.addressRequest(&out, 0, nwk),
        ),
        true,
      };
    },
    .endpoints => blk: {
      var out: [3]u8 = undefined;
      break :blk .{
        exchange.zdoFrame(
          ctx,
          zdo.Cluster.active_endpoints_request,
          zdo.addressRequest(&out, 0, nwk),
        ),
        true,
      };
    },
    .descriptors => blk: {
      if (step >= d.endpoints.len) {
        moveTo(ctx, d, .{ .stage = .basic });
        return queue(ctx, d);
      }
      var out: [4]u8 = undefined;
      const request = zdo.simpleDescriptorRequest(&out, 0, nwk, d.endpoints[step].id);
      break :blk .{ exchange.zdoFrame(ctx, zdo.Cluster.simple_descriptor_request, request), true };
    },
    .basic => blk: {
      var built = exchange.zclFrame(ctx, d, basicEndpoint(d), devices.Cluster.basic, .{
        .cluster_specific = false,
        .from_server = false,
        .sequence = 0,
        .command = zcl.Command.read_attributes,
      });
      var w = exchange.payloadWriter(&built.frame);
      for ([_]u16{ attribute_manufacturer, attribute_model }) |id| {
        w.writeInt(u16, id, .little) catch unreachable;
      }
      exchange.payloadWritten(&built.frame, &w);
      break :blk .{ built, false };
    },
    .bounds => blk: {
      const r = boundsRead(d, step) orelse {
        moveTo(ctx, d, .{ .stage = .setup });
        return queue(ctx, d);
      };
      var built = exchange.zclFrame(ctx, d, r.endpoint, r.cluster, .{
        .cluster_specific = false,
        .from_server = false,
        .sequence = 0,
        .command = zcl.Command.read_attributes,
      });
      var w = exchange.payloadWriter(&built.frame);
      for (r.ids) |id| {
        w.writeInt(u16, id, .little) catch unreachable;
      }
      exchange.payloadWritten(&built.frame, &w);
      break :blk .{ built, false };
    },
    .setup => blk: {
      const planned = stepAt(ctx, d, step) orelse return moveTo(ctx, d, .{ .stage = .ready });
      switch (planned.step) {
        .bind => |b| {
          var out: [22]u8 = undefined;
          const request = zdo.bindRequest(
            &out,
            0,
            d.ieee,
            b.endpoint,
            b.cluster,
            ctx.ieee,
            exchange.coordinator_endpoint,
          );
          break :blk .{ exchange.zdoFrame(ctx, zdo.Cluster.bind_request, request), true };
        },
        .report => |r| {
          var built = exchange.zclFrame(ctx, d, r.endpoint, r.cluster, .{
            .cluster_specific = false,
            .from_server = false,
            .sequence = 0,
            .command = zcl.Command.configure_reporting,
          });
          var w = exchange.payloadWriter(&built.frame);
          r.reporting.write(&w) catch unreachable;
          exchange.payloadWritten(&built.frame, &w);
          break :blk .{ built, false };
        },
      }
    },
    .ready, .failed => return,
  };
  try exchange.add(ctx, .{
    .id = 0,
    .device = d.ieee,
    .purpose = .setup,
    .frame = built.frame,
    .is_zdo = is_zdo,
    .sequence = built.sequence,
  });
}

const attribute_manufacturer = zcl.AttributeId.basic.manufacturer_name;
const attribute_model = zcl.AttributeId.basic.model_identifier;
/// An attribute's value as an integer: none for another type, nor for the value the ZCL reserves
/// for "invalid", all ones unsigned or the lowest signed.
fn integerOf(v: zcl.Value) ?i64 {
  switch (zcl.kindOf(v.type) orelse return null) {
    .unsigned => |size| {
      if (size >= 8) return null;
      if (v.v.u == (@as(u64, 1) << @intCast(@as(u7, size) * 8)) - 1) return null;
      return @intCast(v.v.u);
    },
    .signed => |size| {
      if (size >= 8) return null;
      if (v.v.i == -(@as(i64, 1) << @intCast(@as(u7, size) * 8 - 1))) return null;
      return v.v.i;
    },
    else => return null,
  }
}

/// A read of the attributes that bound one of the device's readings on an endpoint.
const BoundsRead = struct {
  endpoint: u8,
  cluster: u16,
  ids: [2]u16,
};

/// The `index`th read of the attributes that bound the device's readings: for each endpoint, each
/// of its readings that has bounds, in the tables' order, as `skep_device_get_readings()` lists
/// them; null after the last.
fn boundsRead(d: *const State.Device, index: usize) ?BoundsRead {
  var n: usize = 0;
  for (d.endpoints) |e| {
    var definitions = Profile.of(d).definitions();
    while (definitions.next()) |definition| {
      const bounds = readings.boundsOf(definition) orelse continue;
      if (!e.hasInput(definition.cluster)) continue;
      if (n == index) return .{ .endpoint = e.id, .cluster = definition.cluster, .ids = bounds };
      n += 1;
    }
  }
  return null;
}

/// The endpoint to read the Basic cluster from: the first that has it, or the first.
fn basicEndpoint(d: *const State.Device) u8 {
  for (d.endpoints) |e| {
    if (e.hasInput(devices.Cluster.basic)) return e.id;
  }
  return if (d.endpoints.len > 0) d.endpoints[0].id else 1;
}

/// The `index`th step of a device's setup: its profile's, unless the application sets devices up
/// itself.
fn stepAt(ctx: *const Context, d: *const State.Device, index: usize) ?Profile.Planned {
  return switch (ctx.options.setup) {
    .full => Profile.of(d).step(d, index),
    .interview => null,
  };
}

/// Refused a step of its setup: on to the next if it may refuse it, failed otherwise.
fn refused(ctx: *Context, d: *State.Device, error_code: c_int, status: u8) void {
  const step = d.progress.step;
  if (d.progress.stage == .setup) {
    if (stepAt(ctx, d, step)) |planned| {
      if (planned.optional) return moveTo(ctx, d, .{ .stage = .setup, .step = step + 1 });
    }
  }
  fail(ctx, d, error_code, status);
}

/// An exchange of the setup ended. Takes in the answer, then queues the next step.
pub fn ended(ctx: *Context, e: *const exchange.Exchange, outcome: exchange.Outcome) void {
  const d = ctx.state.?.device(e.device) orelse return;
  switch (outcome) {
    // Canceled: taken up again later.
    .failed => return,
    .zdo => |payload| zdoAnswer(ctx, d, payload),
    .zcl => |frame| zclAnswer(ctx, d, frame),
  }
  next(ctx, d);
}

fn zdoAnswer(ctx: *Context, d: *State.Device, payload: []const u8) void {
  const response = zdo.parseResponse(payload) catch return fail(ctx, d, Context.err(.PROTO), 0);
  if (response.status != zdo.Status.success) return refused(ctx, d, 0, response.status);
  const step = d.progress.step;
  switch (d.progress.stage) {
    .node => {
      const node = zdo.NodeDescriptor.parse(payload) catch
        return fail(ctx, d, Context.err(.PROTO), 0);
      d.node = .{
        .type = switch (node.logical_type) {
          .coordinator => .coordinator,
          .router => .router,
          else => .end_device,
        },
        .manufacturer_code = node.manufacturer_code,
        .rx_on_when_idle = node.rx_on_when_idle,
      };
      moveTo(ctx, d, .{ .stage = .endpoints });
    },
    .endpoints => {
      const all = zdo.parseActiveEndpoints(payload) catch
        return fail(ctx, d, Context.err(.PROTO), 0);
      const ids = all[0..@min(all.len, State.max_endpoints)];
      if (ids.len < all.len) {
        const message: driver_layer.Message = .init(
          "device {x:0>16} has {d} endpoints: libskep keeps the first {d}",
          .{ d.ieee, all.len, State.max_endpoints },
        );
        ctx.logMessage(.warning, message.text());
      }
      const endpoints = ctx.gpa.alloc(State.Endpoint, ids.len) catch return;
      for (endpoints, ids) |*e, id| {
        e.* = .{ .id = id };
      }
      State.freeEndpoints(ctx.gpa, d.endpoints);
      d.endpoints = endpoints;
      moveTo(ctx, d, .{ .stage = .descriptors });
    },
    .descriptors => {
      const descriptor = zdo.SimpleDescriptor.parse(payload) catch
        return fail(ctx, d, Context.err(.PROTO), 0);
      if (step >= d.endpoints.len) return;
      const e = &d.endpoints[step];
      if (descriptor.endpoint != e.id) return;
      const input = clusters(ctx, descriptor.input_clusters) catch return;
      const output = clusters(ctx, descriptor.output_clusters) catch {
        ctx.gpa.free(input);
        return;
      };
      ctx.gpa.free(e.input_clusters);
      ctx.gpa.free(e.output_clusters);
      e.* = .{
        .id = e.id,
        .profile = descriptor.profile,
        .device = descriptor.device,
        .input_clusters = input,
        .output_clusters = output,
      };
      moveTo(ctx, d, .{ .stage = .descriptors, .step = step + 1 });
    },
    // A binding.
    .setup => moveTo(ctx, d, .{ .stage = .setup, .step = step + 1 }),
    else => {},
  }
}

fn clusters(ctx: *Context, list: []const u8) error{ OutOfMemory }![]u16 {
  const out = try ctx.gpa.alloc(u16, list.len / 2);
  for (out, 0..) |*c, i| {
    c.* = zdo.clusterAt(list, i);
  }
  return out;
}

fn zclAnswer(ctx: *Context, d: *State.Device, frame: zcl.Frame) void {
  const command = frame.header.command;
  switch (d.progress.stage) {
    .basic => {
      // A device that does not say who made it, or what it is, is set up without an entry.
      if (command == zcl.Command.read_attributes_response) {
        var it: zcl.ReadResponseIterator = .{ .bytes = frame.payload };
        while (it.next() catch null) |a| {
          if (a.status != zcl.Status.success or a.value.type != zcl.Type.char_string) continue;
          const field = switch (a.id) {
            attribute_manufacturer => &d.manufacturer,
            attribute_model => &d.model,
            else => continue,
          };
          State.Device.setText(ctx.gpa, field, a.value.bytesOf()) catch return;
        }
      }
      moveTo(ctx, d, .{ .stage = .bounds });
    },
    .bounds => {
      // The attributes it has, whatever their values: which make a range is for the reading to
      // say. A device that does not say has none.
      const step = d.progress.step;
      if (command == zcl.Command.read_attributes_response) {
        const r = boundsRead(d, step) orelse return;
        var it: zcl.ReadResponseIterator = .{ .bytes = frame.payload };
        while (it.next() catch null) |a| {
          if (a.status != zcl.Status.success) continue;
          const value = integerOf(a.value) orelse continue;
          d.setAttribute(ctx.gpa, .{
            .endpoint = r.endpoint,
            .cluster = r.cluster,
            .id = a.id,
            .value = value,
          }) catch return;
        }
      }
      moveTo(ctx, d, .{ .stage = .bounds, .step = step + 1 });
    },
    .setup => {
      const step = d.progress.step;
      const planned = stepAt(ctx, d, step) orelse return;
      if (planned.step != .report) return;
      const status = if (command == zcl.Command.configure_reporting_response)
        zcl.statusOf(frame.payload, command, planned.step.report.reporting.attribute) catch
          return fail(ctx, d, Context.err(.PROTO), 0)
      else if (command == zcl.Command.default_response)
        (zcl.parseDefaultResponse(frame.payload) catch
          return fail(ctx, d, Context.err(.PROTO), 0)).status
      else
        return;
      if (status != zcl.Status.success) return refused(ctx, d, 0, status);
      moveTo(ctx, d, .{ .stage = .setup, .step = step + 1 });
    },
    else => {},
  }
}

/// Moves a device on, which is worth saving, and reports it ready when it is.
fn moveTo(ctx: *Context, d: *State.Device, progress: State.Progress) void {
  var p = progress;
  if (p.stage == .setup and stepAt(ctx, d, p.step) == null) {
    p = .{ .stage = .ready };
  }
  d.progress = p;
  ctx.stateChanged();
  if (p.stage == .ready) {
    ctx.deviceEvent(.device_ready, d.ieee);
  }
}

/// The device refused a step, or answered what cannot be read.
fn fail(ctx: *Context, d: *State.Device, error_code: c_int, status: u8) void {
  const step = d.progress;
  d.progress = .{ .stage = .failed, .step = step.step };
  ctx.stateChanged();
  ctx.setupFailed(d.ieee, error_code, status, step);
}
