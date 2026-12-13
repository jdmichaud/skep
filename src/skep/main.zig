//! skep: the command-line client of skepd. It turns its arguments into a request of
//! skep-protocol(7), sends it on skepd's socket, and prints the answer, or the events it watches.
//! It holds no Zigbee logic of its own: skepd, and libskep behind it, do the work.

const std = @import("std");
const build_options = @import("build_options");
const commands = @import("commands.zig");
const output = @import("output.zig");

const field = output.field;
const items = output.items;
const showEvent = output.showEvent;
const statusOf = output.statusOf;
const writeError = output.writeError;

const linux = std.os.linux;
const Io = std.Io;

/// Exit statuses.
const ok = 0;
const failed = 1;
const misused = 2;

pub fn main(init: std.process.Init) !u8 {
  const io = init.io;
  var stdout_buffer: [4096]u8 = undefined;
  var stdout_writer: Io.File.Writer = .initStreaming(.stdout(), io, &stdout_buffer);
  const out = &stdout_writer.interface;
  defer out.flush() catch {};
  var stderr_buffer: [1024]u8 = undefined;
  var stderr_writer: Io.File.Writer = .initStreaming(.stderr(), io, &stderr_buffer);
  const err = &stderr_writer.interface;
  defer err.flush() catch {};

  const arena = init.arena.allocator();
  const given = try init.minimal.args.toSlice(arena);
  const args = try arena.alloc([]const u8, given.len -| 1);
  for (args, given[1..]) |*arg, typed| {
    arg.* = typed;
  }
  var call = switch (try commands.parse(arena, args)) {
    .help => |command| {
      if (command) |c| {
        try commands.writeHelp(out, c);
      } else {
        try commands.writeUsage(out);
      }
      return ok;
    },
    .version => {
      try out.writeAll("skep " ++ build_options.version ++ "\n");
      return ok;
    },
    .problem => |p| {
      try commands.writeProblem(err, p);
      return misused;
    },
    .call => |parsed| parsed,
  };
  var request: Io.Writer.Allocating = .init(arena);
  if (call.form.flow == .update) {
    // skepd reads the file, from where it runs: by its whole path. And skep watches, for how
    // far the update is.
    call.arguments = absolute(arena, call.arguments) catch {
      try err.writeAll("skep update: cannot tell the current directory\n");
      return failed;
    };
    try request.writer.writeAll("{\"id\":0,\"method\":\"watch\"}\n");
  }
  try commands.writeRequest(&request.writer, &call);

  const fd = connect(arena, init.environ_map, call.global.socket, err) catch return failed;
  defer _ = linux.close(fd);
  try sendAll(fd, request.written());

  var client: Client = .{ .fd = fd, .arena = arena };
  if (call.form.flow == .watch) return watch(&client, init.gpa, out, err, call.global.json);
  // The request is all: skepd answers, then closes.
  _ = linux.shutdown(fd, linux.SHUT.WR);
  const answered = if (call.form.flow == .update)
    try progress(&client, init.gpa, out, err, call.global.json, try Io.File.stderr().isTty(io))
  else
    try client.nextLine();
  const line = answered orelse {
    try err.print("skep {s}: skepd closed the connection without answering\n", .{ call.name });
    return failed;
  };
  if (call.global.json) {
    try out.print("{s}\n", .{ line });
  }
  const response = output.parse(arena, line) catch {
    try err.print("skep {s}: skepd answered something that is not JSON\n", .{ call.name });
    return failed;
  };
  if (field(response, "error")) |e| {
    try writeError(err, call.name, e);
    return failed;
  }
  const result = field(response, "result") orelse {
    try err.print("skep {s}: skepd answered without a result\n", .{ call.name });
    return failed;
  };
  if (call.global.json) return statusOf(result);
  const now: i64 = @intCast(@divTrunc(Io.Clock.real.now(io).nanoseconds, std.time.ns_per_ms));
  return output.answer(
    &.{ .out = out, .err = err, .call = &call, .result = result, .now = now, .a = arena },
  );
}

// Talking to skepd.

/// Connects to skepd's socket: the one given, $SKEP_SOCKET, or the usual places. Says why it
/// cannot, then fails.
fn connect(
  arena: std.mem.Allocator,
  environ: *const std.process.Environ.Map,
  given: ?[]const u8,
  err: *Io.Writer,
) !linux.fd_t {
  var paths: std.ArrayList([]const u8) = .empty;
  // A socket asked for is the only one tried: falling back to another would act on another
  // network than the one meant.
  if (given orelse environ.get("SKEP_SOCKET")) |path| {
    try paths.append(arena, path);
  } else {
    if (environ.get("XDG_RUNTIME_DIR")) |dir| {
      try paths.append(arena, try std.fmt.allocPrint(arena, "{s}/skep/skepd.sock", .{ dir }));
    }
    try paths.append(arena, "/run/skep/skepd.sock");
  }
  // The most telling reason, from the socket it comes from: one skep may not use, then one
  // nothing listens on, then none at all.
  var denied: ?[]const u8 = null;
  var refused: ?[]const u8 = null;
  for (paths.items) |path| {
    var address: linux.sockaddr.un = .{ .path = @splat(0) };
    if (path.len >= address.path.len) continue;
    @memcpy(address.path[0..path.len], path);
    const fd: linux.fd_t = @intCast(
      linux.socket(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0),
    );
    const e = linux.errno(linux.connect(fd, @ptrCast(&address), @sizeOf(linux.sockaddr.un)));
    if (e == .SUCCESS) return fd;
    _ = linux.close(fd);
    switch (e) {
      .ACCES, .PERM => denied = denied orelse path,
      .CONNREFUSED => refused = refused orelse path,
      else => {},
    }
  }
  if (denied) |path| {
    try err.print(
      "skep: cannot use skepd's socket {s}: permission denied; the system's skepd lets the skep group in\n",
      .{ path },
    );
  } else if (refused) |path| {
    try err.print("skep: nothing answers on {s}; is skepd running?\n", .{ path });
  } else {
    try err.writeAll("skep: no skepd socket at");
    for (paths.items, 0..) |path, i| {
      try err.print("{s} {s}", .{
        if (i == 0) "" else if (i + 1 == paths.items.len) " or" else ",",
        path,
      });
    }
    try err.writeAll("; is skepd running?\n");
  }
  return error.Unreachable;
}

fn sendAll(fd: linux.fd_t, bytes: []const u8) !void {
  var sent: usize = 0;
  while (sent < bytes.len) {
    const n = linux.sendto(fd, bytes[sent..].ptr, bytes.len - sent, linux.MSG.NOSIGNAL, null, 0);
    switch (linux.errno(n)) {
      .SUCCESS => sent += n,
      .INTR => {},
      else => return error.BrokenPipe,
    }
  }
}

/// Lines from skepd.
const Client = struct {
  fd: linux.fd_t,
  arena: std.mem.Allocator,
  buffer: std.ArrayList(u8) = .empty,
  start: usize = 0,

  /// The next line, or null once skepd closed the connection.
  fn nextLine(c: *Client) !?[]const u8 {
    while (true) {
      if (std.mem.indexOfScalarPos(u8, c.buffer.items, c.start, '\n')) |end| {
        const line = c.buffer.items[c.start..end];
        c.start = end + 1;
        return line;
      }
      // The lines taken are dropped before reading more: watch reads for ever.
      const rest = c.buffer.items.len - c.start;
      std.mem.copyForwards(u8, c.buffer.items[0..rest], c.buffer.items[c.start..]);
      c.buffer.items.len = rest;
      c.start = 0;
      var chunk: [4096]u8 = undefined;
      const n = linux.read(c.fd, &chunk, chunk.len);
      switch (linux.errno(n)) {
        .SUCCESS => {},
        .INTR => continue,
        else => return error.ReadFailed,
      }
      if (n == 0) return null;
      try c.buffer.appendSlice(c.arena, chunk[0..n]);
    }
  }
};

/// The arguments of skep update, the file by its whole path: a relative one is from the current
/// directory, which is not skepd's.
fn absolute(arena: std.mem.Allocator, arguments: []const []const u8) ![]const []const u8 {
  const file = arguments[1];
  if (std.fs.path.isAbsolute(file)) return arguments;
  var buffer: [4096]u8 = undefined;
  const n = linux.getcwd(&buffer, buffer.len);
  if (linux.errno(n) != .SUCCESS or n < 2) return error.NoCurrentDirectory;
  // The length counts the terminating NUL.
  const here = buffer[0..n - 1];
  const whole = try arena.dupe([]const u8, arguments);
  whole[1] = try std.fs.path.resolve(arena, &.{ here, file });
  return whole;
}

/// What skepd says until it answers the update, which is returned: how far the update is, shown
/// on a terminal on one line that each step overwrites, or printed as it comes for --json.
fn progress(
  client: *Client,
  gpa: std.mem.Allocator,
  out: *Io.Writer,
  err: *Io.Writer,
  json: bool,
  terminal: bool,
) !?[]const u8 {
  var scratch: std.heap.ArenaAllocator = .init(gpa);
  defer scratch.deinit();
  var shown = false;
  defer if (shown) {
    err.writeAll("\n") catch {};
    err.flush() catch {};
  };
  while (try client.nextLine()) |line| {
    _ = scratch.reset(.retain_capacity);
    const message = output.parse(scratch.allocator(), line) catch return line;
    if (field(message, "event")) |event| {
      if (!std.mem.eql(u8, output.text(event), "update_progress")) continue;
      if (json) {
        try out.print("{s}\n", .{ line });
        try out.flush();
      } else if (terminal) {
        const done = output.integer(field(message, "done")) orelse 0;
        const total = @max(output.integer(field(message, "total")) orelse 1, 1);
        try err.print("\r{d} % of {d} bytes", .{ @divTrunc(done * 100, total), total });
        try err.flush();
        shown = true;
      }
      continue;
    }
    // The answer to the watch, which comes first, says nothing.
    if ((output.integer(field(message, "id")) orelse 1) == 0 and field(message, "error") == null) {
      continue;
    }
    return line;
  }
  return null;
}

fn watch(
  client: *Client,
  gpa: std.mem.Allocator,
  out: *Io.Writer,
  err: *Io.Writer,
  json: bool,
) !u8 {
  // What an event takes to print, freed after it: watch runs for ever.
  var scratch: std.heap.ArenaAllocator = .init(gpa);
  defer scratch.deinit();
  while (try client.nextLine()) |line| {
    _ = scratch.reset(.retain_capacity);
    if (json) {
      try out.print("{s}\n", .{ line });
    } else {
      const message = output.parse(scratch.allocator(), line) catch continue;
      if (field(message, "error")) |e| {
        try writeError(err, "watch", e);
        return failed;
      }
      if (field(message, "event") != null) {
        try showEvent(out, message);
      }
    }
    try out.flush();
  }
  try err.writeAll("skep watch: skepd closed the connection\n");
  return failed;
}

test "a socket asked for is the only one tried" {
  var tmp = std.testing.tmpDir(.{});
  defer tmp.cleanup();
  var buffer: [128]u8 = undefined;
  // In /tmp: the build directory may be on a filesystem without sockets, such as sshfs.
  const dir = try std.fmt.bufPrintSentinel(&buffer, "/tmp/skep-test-{s}", .{ &tmp.sub_path }, 0);
  _ = linux.mkdir(dir, 0o700);
  defer _ = linux.rmdir(dir);
  var skep_buffer: [160]u8 = undefined;
  const skep_dir = try std.fmt.bufPrintSentinel(&skep_buffer, "{s}/skep", .{ dir }, 0);
  _ = linux.mkdir(skep_dir, 0o700);
  defer _ = linux.rmdir(skep_dir);
  // A skepd at the default path.
  var path_buffer: [192]u8 = undefined;
  const path = try std.fmt.bufPrintSentinel(&path_buffer, "{s}/skepd.sock", .{ skep_dir }, 0);
  const listener: linux.fd_t = @intCast(
    linux.socket(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0),
  );
  defer _ = linux.close(listener);
  var address: linux.sockaddr.un = .{ .path = @splat(0) };
  @memcpy(address.path[0..path.len], path);
  try std.testing.expectEqual(
    .SUCCESS,
    linux.errno(linux.bind(listener, @ptrCast(&address), @sizeOf(linux.sockaddr.un))),
  );
  defer _ = linux.unlink(path);
  try std.testing.expectEqual(.SUCCESS, linux.errno(linux.listen(listener, 1)));

  var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
  defer arena.deinit();
  var environ: std.process.Environ.Map = .init(std.testing.allocator);
  defer environ.deinit();
  try environ.put("XDG_RUNTIME_DIR", dir);
  var err_buffer: [256]u8 = undefined;
  var err: Io.Writer = .fixed(&err_buffer);
  // Found by default.
  _ = linux.close(try connect(arena.allocator(), &environ, null, &err));
  // Not when another is asked for, by the environment or by --socket.
  try environ.put("SKEP_SOCKET", "/tmp/skep-test-none/skepd.sock");
  try std.testing.expectError(error.Unreachable, connect(arena.allocator(), &environ, null, &err));
  try std.testing.expectEqualStrings(
    "skep: no skepd socket at /tmp/skep-test-none/skepd.sock; is skepd running?\n",
    err.buffered(),
  );
  err.end = 0;
  try std.testing.expectError(
    error.Unreachable,
    connect(arena.allocator(), &environ, "/tmp/skep-test-none/other.sock", &err),
  );
}

test {
  _ = commands;
  _ = output;
}
