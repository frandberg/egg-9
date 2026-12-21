//! What a host does with `Request.capture`, the part every host does the same way: the paths asked
//! for, kept until a frame is read back (`Captures`), and a readback written as a PNG (`writePng`).
//! Reading the frame back is the host's own — a window's surface under the runtime, a viewport's
//! target in the editor.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const utils = @import("utils");
const interface = @import("interface.zig");

const log = std.log.scoped(.application);

/// What `writePng` fails with: a format it cannot write, memory, and writing the file.
pub const WriteError = error{CaptureFormatUnsupported} || std.mem.Allocator.Error || utils.file.WriteAtomicallyError;

/// Write `texels`, a readback of `size` pixels in `format` — rows tightly packed, top row first, as
/// `CommandBuffer.copySurfaceToBuffer` and `copyOffscreenTargetToBuffer` write them — to `path` as an
/// 8-bit RGBA PNG, its pixels stored as `compression` says, whole or not at all. A format of four 8-bit normalized channels in any order
/// (`Format.Color.rgba8Order`); any other is `error.CaptureFormatUnsupported`. Its bytes are written as
/// they are encoded: an `_srgb` output's are sRGB already, and a `_unorm` output holds what its passes
/// encoded for the display.
pub fn writePng(allocator: std.mem.Allocator, io: std.Io, path: []const u8, texels: []const u8, size: math.Size2Du, format: core.Gpu.Format.Color, compression: utils.png.Compression) WriteError!void {
    const order = format.rgba8Order() orelse return error.CaptureFormatUnsupported;
    std.debug.assert(texels.len == @as(usize, size.width) * size.height * 4);
    const rgba = try allocator.alloc(u8, texels.len);
    defer allocator.free(rgba);
    var texel: usize = 0;
    while (texel < texels.len) : (texel += 4) {
        const from = texels[texel..][0..4];
        rgba[texel..][0..4].* = .{ from[order[0]], from[order[1]], from[order[2]], from[order[3]] };
    }
    var png: std.Io.Writer.Allocating = .init(allocator);
    defer png.deinit();
    utils.png.writeRgba8(allocator, &png.writer, size.width, size.height, rgba, compression) catch |err| switch (err) {
        // Written into memory: a write that fails is out of memory.
        error.WriteFailed => return error.OutOfMemory,
        error.OutOfMemory => |e| return e,
    };
    try utils.file.writeAtomically(io, path, png.written());
}

/// The captures a host was asked for (`Request.capture`) and has not written yet: each path its own
/// copy, so the app's may go as soon as `onUpdate` returns. The next frame read back is written to
/// every one of them (`write`). Every call takes the allocator its paths are kept in, as std's
/// containers do, so a host may hold it as a plain field.
pub const Captures = struct {
    paths: std.ArrayList([]u8) = .empty,

    pub fn deinit(self: *Captures, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.paths.deinit(allocator);
    }

    /// Keep `capture`'s path for the next frame read back. Out of memory is a capture not taken, logged
    /// as a warning: what a host does with any capture it cannot make.
    pub fn ask(self: *Captures, allocator: std.mem.Allocator, capture: interface.Request.Capture) void {
        self.paths.ensureUnusedCapacity(allocator, 1) catch return warnUntaken(capture.path);
        const path = allocator.dupe(u8, capture.path) catch return warnUntaken(capture.path);
        self.paths.appendAssumeCapacity(path);
    }

    fn warnUntaken(path: []const u8) void {
        log.warn("frame not captured to {s}: out of memory", .{path});
    }

    /// Whether a capture waits for the next frame.
    pub fn isPending(self: *const Captures) bool {
        return self.paths.items.len > 0;
    }

    /// Write the frame read back — `texels` of `size` in `format`, as `writePng` takes them — to every
    /// path waiting, stored as `compression` says, each failure a warning naming its path, and forget
    /// them all.
    pub fn write(self: *Captures, allocator: std.mem.Allocator, io: std.Io, texels: []const u8, size: math.Size2Du, format: core.Gpu.Format.Color, compression: utils.png.Compression) void {
        for (self.paths.items) |path| {
            writePng(allocator, io, path, texels, size, format, compression) catch |err| log.warn("frame not captured to {s}: {t}", .{ path, err });
        }
        self.clear(allocator);
    }

    /// Forget every capture waiting, each a warning saying `why`: the frame they waited for will not
    /// come — the host's read of it failed, or the app stopped first.
    pub fn drop(self: *Captures, allocator: std.mem.Allocator, why: []const u8) void {
        for (self.paths.items) |path| log.warn("frame not captured to {s}: {s}", .{ path, why });
        self.clear(allocator);
    }

    fn clear(self: *Captures, allocator: std.mem.Allocator) void {
        for (self.paths.items) |path| allocator.free(path);
        self.paths.clearRetainingCapacity();
    }
};

/// A temporary directory's absolute path joined with `name`, for a test writing a file there.
fn testPath(tmp: std.testing.TmpDir, name: []const u8) ![]u8 {
    const directory = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(directory);
    return std.fs.path.join(std.testing.allocator, &.{ directory, name });
}

fn readTestFile(path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .unlimited);
}

// A BGRA readback, as a Metal surface's is, written as RGBA: the file is exactly the PNG of the
// reordered pixels — red where blue was read — and the writer is deterministic, so the bytes compare.
test "a readback is written as the PNG of its pixels in RGBA order, whatever its format's order" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try testPath(tmp, "frame.png");
    defer std.testing.allocator.free(path);

    const bgra = [_]u8{ 255, 64, 188, 128, 0, 0, 255, 255, 10, 20, 30, 40 };
    const rgba = [_]u8{ 188, 64, 255, 128, 255, 0, 0, 255, 30, 20, 10, 40 };
    var expected: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer expected.deinit();
    try utils.png.writeRgba8(std.testing.allocator, &expected.writer, 3, 1, &rgba, .fast);

    try writePng(std.testing.allocator, std.testing.io, path, &bgra, .{ .width = 3, .height = 1 }, .b8g8r8a8_srgb, .fast);
    const written = try readTestFile(path);
    defer std.testing.allocator.free(written);
    try std.testing.expectEqualSlices(u8, expected.written(), written);

    // An RGBA readback is written as it is.
    try writePng(std.testing.allocator, std.testing.io, path, &rgba, .{ .width = 3, .height = 1 }, .r8g8b8a8_unorm, .fast);
    const again = try readTestFile(path);
    defer std.testing.allocator.free(again);
    try std.testing.expectEqualSlices(u8, expected.written(), again);
}

test "a readback of a format with no 8-bit RGBA form is refused by name, and a path nowhere fails" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const missing = try testPath(tmp, "no/such/directory/frame.png");
    defer std.testing.allocator.free(missing);
    const texels: [8]u8 = @splat(0);
    try std.testing.expectError(error.CaptureFormatUnsupported, writePng(std.testing.allocator, std.testing.io, missing, &texels, .{ .width = 1, .height = 1 }, .r16g16b16a16_sfloat, .fast));
    try std.testing.expectError(error.FileNotFound, writePng(std.testing.allocator, std.testing.io, missing, texels[0..4], .{ .width = 1, .height = 1 }, .r8g8b8a8_srgb, .fast));
}

// The app's path is its own to reuse once `onUpdate` returns: the host's copy is what is written. Two
// asked before a frame each get that frame; one that cannot be written is a warning, and the rest are
// written all the same.
test "every capture asked for gets the next frame, from the host's own copy of its path" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const first = try testPath(tmp, "first.png");
    defer std.testing.allocator.free(first);
    const second = try testPath(tmp, "second.png");
    defer std.testing.allocator.free(second);
    const nowhere = try testPath(tmp, "missing/third.png");
    defer std.testing.allocator.free(nowhere);

    var captures: Captures = .{};
    defer captures.deinit(std.testing.allocator);
    try std.testing.expect(!captures.isPending());
    var app_buffer: [256]u8 = undefined;
    @memcpy(app_buffer[0..first.len], first);
    captures.ask(std.testing.allocator, .{ .path = app_buffer[0..first.len] });
    @memset(&app_buffer, 'x');
    captures.ask(std.testing.allocator, .{ .path = nowhere });
    captures.ask(std.testing.allocator, .{ .path = second });
    try std.testing.expect(captures.isPending());

    const texels = [_]u8{ 1, 2, 3, 4 };
    {
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        captures.write(std.testing.allocator, std.testing.io, &texels, .{ .width = 1, .height = 1 }, .r8g8b8a8_srgb, .fast);
    }
    try std.testing.expect(!captures.isPending());
    for ([_][]const u8{ first, second }) |path| {
        const written = try readTestFile(path);
        std.testing.allocator.free(written);
    }
}

test "a capture asked for without the memory to keep its path is not taken, and nothing leaks" {
    var index: usize = 0;
    while (index < 2) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var captures: Captures = .{};
        defer captures.deinit(failing.allocator());
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        captures.ask(failing.allocator(), .{ .path = "shot.png" });
        try std.testing.expect(!captures.isPending());
    }
}
