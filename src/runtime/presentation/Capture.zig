//! The frames the runtime writes as PNGs: those its app asks for (`application.Request.capture`). Each is the app's first canvas's surface as the frame presented it: copied out after
//! everything the app drew (`copy`), read back once the frame is submitted (`finish`).
//!
//! A capture that cannot be made — no memory, a path not writable, a frame the copy refuses — is a
//! warning, and the program runs on.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const application = @import("application");

const Gpu = core.Gpu;
const log = std.log.scoped(.runtime);

const Capture = @This();

allocator: std.mem.Allocator,
/// What the app asked for and the next presented frame is written to.
asked: application.capture.Captures,
/// Frames presented on the surface so far; the frame being drawn is not yet among them.
presented: u64 = 0,
/// Where a frame's image is copied: made for the first capture, made again when the surface's size
/// changes, `readback_size` bytes.
readback: ?Gpu.Buffer.Handle = null,
readback_size: usize = 0,
/// What the frame being drawn copied into `readback`: its size and format, read back by `finish`.
copied: ?Copied = null,

const Copied = struct { size: math.Size2Du, format: Gpu.Format.Color };

pub fn init(allocator: std.mem.Allocator) Capture {
    return .{ .allocator = allocator, .asked = .{} };
}

/// `gpu` is the device the readback buffer was made on, idle by now; `null` when none was made.
pub fn deinit(self: *Capture, gpu: ?Gpu.Context) void {
    if (self.readback) |buffer| gpu.?.destroyBuffer(buffer);
    self.asked.drop(self.allocator, "the program ended first");
    self.asked.deinit(self.allocator);
}

/// The app asked for the next presented frame (`Request.capture`): its path copied, as the app's is
/// its own once `onUpdate` returns.
pub fn ask(self: *Capture, capture: application.Request.Capture) void {
    self.asked.ask(self.allocator, capture);
}

/// Whether the next frame presented is written: the app asked for it.
pub fn isDue(self: *const Capture) bool {
    return self.asked.isPending();
}

/// At the end of a frame's recording, after the app drew: when the frame is due, copy `surface`'s image
/// into the readback buffer on a command buffer of `frame` vended after the app's. A frame with no
/// image of the surface shows nothing there, and the capture waits for the next one presented; any
/// other refusal is a warning, and what was due is dropped.
pub fn copy(self: *Capture, gpu: Gpu.Context, frame: core.rendering.Frame, surface: Gpu.Surface.Handle) void {
    if (!self.isDue()) return;
    self.record(gpu, frame, surface) catch |err| switch (err) {
        error.AttachmentUnavailable => {},
        else => self.dropDue(@errorName(err)),
    };
}

fn record(self: *Capture, gpu: Gpu.Context, frame: core.rendering.Frame, surface: Gpu.Surface.Handle) !void {
    const size = try gpu.surfaceSize(surface);
    const format = try gpu.surfaceFormat(surface);
    const needed = Gpu.OffscreenTarget.computeReadbackSize(size, .{ .color = format }) orelse return error.ReadbackFormatUnsupported;
    if (self.readback == null or self.readback_size != needed) {
        const replacement = try gpu.createReadbackBuffer(needed);
        if (self.readback) |old| gpu.destroyBuffer(old);
        self.readback = replacement;
        self.readback_size = needed;
    }
    const cmd = try frame.commandBuffer();
    try cmd.copySurfaceToBuffer(surface, self.readback.?);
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

/// The presented frame `texels` — of `size`, in `format` — to every path asked for.
fn write(self: *Capture, io: std.Io, texels: []const u8, size: math.Size2Du, format: Gpu.Format.Color) void {
    self.asked.write(self.allocator, io, texels, size, format);
}

/// What was due this frame, dropped with a warning saying `why`.
fn dropDue(self: *Capture, why: []const u8) void {
    self.asked.drop(self.allocator, why);
}

// The frame after the app asks is due, and once written nothing is.
test "a frame is due when the app asked for it, and written to where it asked" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var capture = Capture.init(std.testing.allocator);
    defer capture.deinit(null);
    try std.testing.expect(!capture.isDue());

    const asked = try std.fs.path.join(std.testing.allocator, &.{ root, "asked.png" });
    defer std.testing.allocator.free(asked);
    capture.ask(.{ .path = asked });
    try std.testing.expect(capture.isDue());
    capture.presented += 1;
    const texels = [_]u8{ 255, 0, 0, 255 };
    capture.write(std.testing.io, &texels, .{ .width = 1, .height = 1 }, .b8g8r8a8_srgb);
    try std.testing.expect(!capture.isDue());
    std.testing.allocator.free(try std.Io.Dir.cwd().readFileAlloc(std.testing.io, asked, std.testing.allocator, .unlimited));
}
