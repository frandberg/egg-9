//! The frames the runtime writes as PNGs: those its app asks for (`application.Request.capture`) and,
//! when the program's environment says so, every Nth frame presented — a run captured with no code
//! (`Run`). A headless run counts every frame as presented, drawn or not: one drawing only its
//! captures (`EGG9_HEADLESS_DRAW=captures`) draws the frames this says are due (`isDrawn`) and counts
//! the rest (`countUndrawn`), so its files are the frames a run drawing every frame would write. Each
//! is the app's first canvas's target as the frame drew it — a window's surface as it
//! presented it, or the offscreen target of a run with no window: copied out after everything the app
//! drew (`copy`), read back once the frame is submitted (`finish`).
//!
//! Every capture's pixels are compressed, or stored as they are when the environment says so
//! (`EGG9_CAPTURE_COMPRESSION`, `compressionFromEnviron`).
//!
//! A capture that cannot be made — no memory, a path not writable, a frame the copy refuses — is a
//! warning, and the program runs on.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const application = @import("application");
const utils = @import("utils");
const headless = @import("../platform/headless.zig");

const Gpu = core.Gpu;
const log = std.log.scoped(.runtime);

const Capture = @This();

allocator: std.mem.Allocator,
/// What the app asked for and the next presented frame is written to.
asked: application.capture.Captures,
/// The run the program's environment asks for, if it asks for one.
run: ?Run,
/// How every capture's pixels are stored, asked and the run's alike.
compression: utils.png.Compression,
/// Frames presented so far — headless, every frame, drawn or not; the frame being drawn is not yet
/// among them.
presented: u64 = 0,
/// Where a frame's image is copied: made for the first capture, made again when the target's size
/// changes, `readback_size` bytes.
readback: ?Gpu.Buffer.Handle = null,
readback_size: usize = 0,
/// What the frame being drawn copied into `readback`: its size and format, read back by `finish`.
copied: ?Copied = null,

const Copied = struct { size: math.Size2Du, format: Gpu.Format.Color };

/// Every `every`th frame presented written to `directory` as `frame-000001.png`, `frame-000002.png`, …:
/// what `EGG9_CAPTURE_DIR` and `EGG9_CAPTURE_EVERY` ask for.
pub const Run = struct {
    /// Owned; made if it did not exist.
    directory: []u8,
    every: u32,

    pub const directory_variable = "EGG9_CAPTURE_DIR";
    pub const every_variable = "EGG9_CAPTURE_EVERY";

    /// The run `environ` asks for: `EGG9_CAPTURE_DIR`, a directory, made with its parents if it is
    /// not there, and `EGG9_CAPTURE_EVERY`, a count of presented frames, a whole number from 1.
    /// `null` when neither is set — and, logged as a warning, when only one is, the count is not one,
    /// or the directory cannot be made.
    pub fn fromEnviron(allocator: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map) std.mem.Allocator.Error!?Run {
        const directory = environ.get(directory_variable);
        const every_text = environ.get(every_variable);
        if (directory == null and every_text == null) return null;
        if (directory == null or every_text == null) {
            log.warn("{s} is set without {s}: no frames are captured", .{ if (directory == null) every_variable else directory_variable, if (directory == null) directory_variable else every_variable });
            return null;
        }
        const every = std.fmt.parseInt(u32, every_text.?, 10) catch 0;
        if (every == 0) {
            log.warn("{s} is \"{s}\", not a whole number of frames from 1: no frames are captured", .{ every_variable, every_text.? });
            return null;
        }
        std.Io.Dir.cwd().createDirPath(io, directory.?) catch |err| {
            log.warn("{s} {s} cannot be made: {t}; no frames are captured", .{ directory_variable, directory.?, err });
            return null;
        };
        return .{ .directory = try allocator.dupe(u8, directory.?), .every = every };
    }

    /// Where the run's `number`th frame is written, from 1: owned by the caller.
    fn formatPath(self: Run, allocator: std.mem.Allocator, number: u64) std.mem.Allocator.Error![]u8 {
        return std.fmt.allocPrint(allocator, "{s}/frame-{d:0>6}.png", .{ self.directory, number });
    }
};

pub const compression_variable = "EGG9_CAPTURE_COMPRESSION";

/// How `environ` asks captures to be stored: `EGG9_CAPTURE_COMPRESSION`, `fast` — deflate at its
/// fastest, the default — or `none`, the pixels as they are, which a debug build writes about seven
/// times as fast at fifty times the size. Any other value is a warning, and `fast`.
pub fn compressionFromEnviron(environ: *const std.process.Environ.Map) utils.png.Compression {
    const text = environ.get(compression_variable) orelse return .fast;
    return std.meta.stringToEnum(utils.png.Compression, text) orelse {
        log.warn("{s} is \"{s}\", not fast or none: captures are compressed fast", .{ compression_variable, text });
        return .fast;
    };
}

/// What `init` fails with: memory for the run's directory.
pub const InitError = std.mem.Allocator.Error;

/// Captures for a program started with `environ`, stored as it says, whose run, if it asks for one,
/// starts now.
pub fn init(allocator: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map) InitError!Capture {
    return .{
        .allocator = allocator,
        .asked = .{},
        .run = try Run.fromEnviron(allocator, io, environ),
        .compression = compressionFromEnviron(environ),
    };
}

/// `gpu` is the device the readback buffer was made on, idle by now; `null` when none was made.
pub fn deinit(self: *Capture, gpu: ?Gpu.Context) void {
    if (self.readback) |buffer| gpu.?.destroyBuffer(buffer);
    self.asked.drop(self.allocator, "the program ended first");
    self.asked.deinit(self.allocator);
    if (self.run) |run| self.allocator.free(run.directory);
}

/// The app asked for the next presented frame (`Request.capture`): its path copied, as the app's is
/// its own once `onUpdate` returns.
pub fn ask(self: *Capture, capture: application.Request.Capture) void {
    self.asked.ask(self.allocator, capture);
}

/// Whether the next frame presented is written: the app asked, or it is the run's.
pub fn isDue(self: *const Capture) bool {
    if (self.asked.isPending()) return true;
    const run = self.run orelse return false;
    return (self.presented + 1) % run.every == 0;
}

/// Whether a headless frame drawing as `draw` says is drawn: every frame for `.all`; for `.captures`,
/// a frame due (`isDue`) or `is_final`, the run's last — its final state drawn though nothing captures
/// it. A frame not drawn is counted with `countUndrawn`.
pub fn isDrawn(self: *const Capture, draw: headless.Draw, is_final: bool) bool {
    return switch (draw) {
        .all => true,
        .captures => is_final or self.isDue(),
    };
}

/// A headless frame not drawn (`isDrawn`), counted as presented: a run's schedule counts every
/// headless frame, so the run's Nth file is its N·`every`th frame whichever frames were drawn. Never a
/// frame due, which is drawn.
pub fn countUndrawn(self: *Capture) void {
    std.debug.assert(!self.isDue());
    self.presented += 1;
}

/// At the end of a frame's recording, after the app drew: when the frame is due, copy `target`'s image
/// — a surface's, or a `readable` offscreen target's — into the readback buffer on a command buffer of
/// `frame` vended after the app's. A frame with no image of a surface shows nothing there, and the
/// capture waits for the next one presented; any other refusal is a warning, and what was due is
/// dropped.
pub fn copy(self: *Capture, gpu: Gpu.Context, frame: core.rendering.Frame, target: core.rendering.RenderTarget) void {
    if (!self.isDue()) return;
    self.record(gpu, frame, target) catch |err| switch (err) {
        error.AttachmentUnavailable => {},
        else => self.dropDue(@errorName(err)),
    };
}

fn record(self: *Capture, gpu: Gpu.Context, frame: core.rendering.Frame, target: core.rendering.RenderTarget) !void {
    const size = try target.findSize(gpu);
    const format = switch (try target.findFormat(gpu)) {
        .color => |color| color,
        .depth, .stencil, .depth_stencil => return error.ReadbackFormatUnsupported,
    };
    const needed = Gpu.OffscreenTarget.computeReadbackSize(size, .{ .color = format }) orelse return error.ReadbackFormatUnsupported;
    if (self.readback == null or self.readback_size != needed) {
        const replacement = try gpu.createReadbackBuffer(needed);
        if (self.readback) |old| gpu.destroyBuffer(old);
        self.readback = replacement;
        self.readback_size = needed;
    }
    const cmd = try frame.commandBuffer();
    switch (target) {
        .surface => |surface| try cmd.copySurfaceToBuffer(surface, self.readback.?),
        .offscreen => |offscreen| try cmd.copyOffscreenTargetToBuffer(offscreen, self.readback.?),
    }
    self.copied = .{ .size = size, .format = format };
}

/// Once the frame is submitted, `shown` whether it presented anything: a frame copied is read back —
/// a stall of the device, which a capture is worth — and written to every path waiting.
pub fn finish(self: *Capture, io: std.Io, gpu: Gpu.Context, shown: bool) void {
    if (shown) self.presented += 1;
    const copied = self.copied orelse return;
    self.copied = null;
    const texels = gpu.readbackBytes(self.readback.?) catch |err| return self.dropDue(@errorName(err));
    self.write(io, texels, copied.size, copied.format);
}

/// The presented frame `texels` — of `size`, in `format` — to every path asked for and, when it is
/// the run's, to the run's next file.
fn write(self: *Capture, io: std.Io, texels: []const u8, size: math.Size2Du, format: Gpu.Format.Color) void {
    self.asked.write(self.allocator, io, texels, size, format, self.compression);
    const run = self.run orelse return;
    if (self.presented % run.every != 0) return;
    const number = self.presented / run.every;
    const path = run.formatPath(self.allocator, number) catch return log.warn("frame {d} of the capture run not written: out of memory", .{number});
    defer self.allocator.free(path);
    application.capture.writePng(self.allocator, io, path, texels, size, format, self.compression) catch |err| log.warn("frame not captured to {s}: {t}", .{ path, err });
}

/// What was due this frame, dropped with a warning saying `why`.
fn dropDue(self: *Capture, why: []const u8) void {
    self.asked.drop(self.allocator, why);
    const run = self.run orelse return;
    if ((self.presented + 1) % run.every == 0) log.warn("frame {d} of the capture run not captured: {s}", .{ (self.presented + 1) / run.every, why });
}

fn testEnviron(pairs: []const [2][]const u8) !std.process.Environ.Map {
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    errdefer environ.deinit();
    for (pairs) |pair| try environ.put(pair[0], pair[1]);
    return environ;
}

fn expectNoRun(pairs: []const [2][]const u8) !void {
    var environ = try testEnviron(pairs);
    defer environ.deinit();
    try std.testing.expectEqual(null, try Run.fromEnviron(std.testing.allocator, std.testing.io, &environ));
}

test "a capture run is asked for by a directory and a count together, the directory made" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    const directory = try std.fs.path.join(std.testing.allocator, &.{ root, "shots", "today" });
    defer std.testing.allocator.free(directory);

    var environ = try testEnviron(&.{ .{ Run.directory_variable, directory }, .{ Run.every_variable, "30" } });
    defer environ.deinit();
    const run = (try Run.fromEnviron(std.testing.allocator, std.testing.io, &environ)).?;
    defer std.testing.allocator.free(run.directory);
    try std.testing.expectEqualStrings(directory, run.directory);
    try std.testing.expectEqual(@as(u32, 30), run.every);
    var made = try std.Io.Dir.cwd().openDir(std.testing.io, directory, .{});
    made.close(std.testing.io);

    const path = try run.formatPath(std.testing.allocator, 7);
    defer std.testing.allocator.free(path);
    const expected = try std.fmt.allocPrint(std.testing.allocator, "{s}/frame-000007.png", .{directory});
    defer std.testing.allocator.free(expected);
    try std.testing.expectEqualStrings(expected, path);
}

test "no capture run without both variables or with a count that is no whole number from 1" {
    try expectNoRun(&.{});
    // Each of these is a mistake the program warns of.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    try expectNoRun(&.{.{ Run.directory_variable, "shots" }});
    try expectNoRun(&.{.{ Run.every_variable, "30" }});
    try expectNoRun(&.{ .{ Run.directory_variable, "shots" }, .{ Run.every_variable, "0" } });
    try expectNoRun(&.{ .{ Run.directory_variable, "shots" }, .{ Run.every_variable, "-3" } });
    try expectNoRun(&.{ .{ Run.directory_variable, "shots" }, .{ Run.every_variable, "thirty" } });
}

test "captures are compressed fast unless the environment asks for none, and fast for any other value" {
    var unset = try testEnviron(&.{});
    defer unset.deinit();
    try std.testing.expectEqual(utils.png.Compression.fast, compressionFromEnviron(&unset));
    var none = try testEnviron(&.{.{ compression_variable, "none" }});
    defer none.deinit();
    try std.testing.expectEqual(utils.png.Compression.none, compressionFromEnviron(&none));
    var fast = try testEnviron(&.{.{ compression_variable, "fast" }});
    defer fast.deinit();
    try std.testing.expectEqual(utils.png.Compression.fast, compressionFromEnviron(&fast));

    // Each of these is a mistake the program warns of.
    const log_level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = log_level;
    for ([_][]const u8{ "None", "fastest", "", "0" }) |text| {
        var other = try testEnviron(&.{.{ compression_variable, text }});
        defer other.deinit();
        try std.testing.expectEqual(utils.png.Compression.fast, compressionFromEnviron(&other));
    }
}

// A run drawing only its captures draws the frames due and the last, and nothing between: with a run of
// every third frame of eight, the third and the sixth, the seventh once the app asks after the sixth, and
// the eighth as the last. Counted whether drawn or not, so the run's files keep their numbers.
test "a run drawing its captures draws the frames due and the last, and counts the rest" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var environ = try testEnviron(&.{ .{ Run.directory_variable, root }, .{ Run.every_variable, "3" } });
    defer environ.deinit();
    var capture = try Capture.init(std.testing.allocator, std.testing.io, &environ);
    defer capture.deinit(null);
    const asked = try std.fs.path.join(std.testing.allocator, &.{ root, "asked.png" });
    defer std.testing.allocator.free(asked);

    var drawn: [8]bool = undefined;
    for (&drawn, 1..) |*is_drawn, number| {
        try std.testing.expect(capture.isDrawn(.all, false));
        is_drawn.* = capture.isDrawn(.captures, number == drawn.len);
        if (!is_drawn.*) {
            capture.countUndrawn();
            continue;
        }
        capture.presented += 1;
        if (capture.asked.isPending()) capture.asked.write(capture.allocator, std.testing.io, &.{ 255, 0, 0, 255 }, .{ .width = 1, .height = 1 }, .b8g8r8a8_srgb, capture.compression);
        if (number == 6) capture.ask(.{ .path = asked });
    }
    try std.testing.expectEqualSlices(bool, &.{ false, false, true, false, false, true, true, true }, &drawn);
    try std.testing.expectEqual(@as(u64, 8), capture.presented);
}

// A run of every third frame is due on the third, sixth, … presented, and only then; a capture the app
// asks for makes the next frame due whatever the run says, and is written with it.
test "a frame is due when the app asked or the run reaches its count, and is written to each" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var environ = try testEnviron(&.{ .{ Run.directory_variable, root }, .{ Run.every_variable, "3" } });
    defer environ.deinit();
    var capture = try Capture.init(std.testing.allocator, std.testing.io, &environ);
    defer capture.deinit(null);

    var due: [7]bool = undefined;
    for (&due) |*is_due| {
        is_due.* = capture.isDue();
        capture.presented += 1;
    }
    try std.testing.expectEqualSlices(bool, &.{ false, false, true, false, false, true, false }, &due);

    // Seven presented: the eighth is not the run's, but the app asked for it.
    const asked = try std.fs.path.join(std.testing.allocator, &.{ root, "asked.png" });
    defer std.testing.allocator.free(asked);
    capture.ask(.{ .path = asked });
    try std.testing.expect(capture.isDue());
    capture.presented += 1;
    const texels = [_]u8{ 255, 0, 0, 255 };
    capture.write(std.testing.io, &texels, .{ .width = 1, .height = 1 }, .b8g8r8a8_srgb);
    // What was asked is written; the ninth is due again, as the run's third.
    try std.testing.expect(!capture.asked.isPending());
    try std.testing.expect(capture.isDue());
    std.testing.allocator.free(try std.Io.Dir.cwd().readFileAlloc(std.testing.io, asked, std.testing.allocator, .unlimited));
    // Not the run's: its second file is the sixth frame's, never written here.
    const second = try std.fs.path.join(std.testing.allocator, &.{ root, "frame-000002.png" });
    defer std.testing.allocator.free(second);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().readFileAlloc(std.testing.io, second, std.testing.allocator, .unlimited));

    capture.presented += 1;
    capture.write(std.testing.io, &texels, .{ .width = 1, .height = 1 }, .b8g8r8a8_srgb);
    const third = try std.fs.path.join(std.testing.allocator, &.{ root, "frame-000003.png" });
    defer std.testing.allocator.free(third);
    std.testing.allocator.free(try std.Io.Dir.cwd().readFileAlloc(std.testing.io, third, std.testing.allocator, .unlimited));
}
