//! A headless canvas on a real device: its sizes, the offscreen target a frame draws into, and that
//! frame captured by a run of the program's environment, every headless frame counted as presented.

const std = @import("std");
const core = @import("core");
const math = @import("math");
const utils = @import("utils");
const gpu_backend = @import("gpu_backend");
const CanvasOffscreen = @import("CanvasOffscreen.zig");
const Capture = @import("Capture.zig");

/// The clear, in linear color, that an sRGB target stores as `encoded`: each color channel through the
/// sRGB curve's inverse, alpha as it is — so the bytes read back are `encoded`, exactly.
fn linearClear(encoded: [4]u8) [4]f32 {
    var clear: [4]f32 = undefined;
    for (clear[0..3], encoded[0..3]) |*channel, byte| {
        const value = @as(f64, @floatFromInt(byte)) / 255.0;
        channel.* = @floatCast(if (value <= 0.04045) value / 12.92 else std.math.pow(f64, (value + 0.055) / 1.055, 2.4));
    }
    clear[3] = @as(f32, @floatFromInt(encoded[3])) / 255.0;
    return clear;
}

fn readTestFile(path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .unlimited);
}

// The canvas answers as a window of its size on a display of scale 1 would, its target the offscreen
// one of that size in a window's format. Two frames each draw it a color, and a run of every second
// frame writes the second alone: the first frame is presented though no window shows it, or the run's
// first file would be the third frame's and never written here. The file is exactly the PNG of the
// second color in RGBA order — red where the BGRA target holds blue — on every pixel.
test "a headless canvas is its window's size at scale 1, drawn into and captured as presented" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(3));
    const gpu = backend.gpuContext();
    const size: math.Size2Du = .{ .width = 3, .height = 2 };

    var offscreen = try CanvasOffscreen.init(gpu, size, 1);
    defer offscreen.deinit();
    const canvas = offscreen.canvas();
    try std.testing.expectEqual(size, try canvas.framebufferSize());
    try std.testing.expectEqual(size, try canvas.windowSize());
    try std.testing.expectEqual(math.Vec2f{ .x = 1, .y = 1 }, try canvas.contentScale());
    try canvas.setCursorMode(.hidden);
    try canvas.setCursorShape(.hand);
    const target = try canvas.target();
    try std.testing.expectEqual(core.rendering.RenderTarget{ .offscreen = offscreen.target }, target);
    try std.testing.expectEqual(size, try target.findSize(gpu));
    try std.testing.expectEqual(core.Gpu.Format{ .color = .b8g8r8a8_srgb }, try target.findFormat(gpu));

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try environ.put(Capture.Run.directory_variable, root);
    try environ.put(Capture.Run.every_variable, "2");
    var capture = try Capture.init(std.testing.allocator, std.testing.io, &environ);
    defer capture.deinit(gpu);

    // RGBA, as the PNG holds them: four distinct channels, so an order swapped shows.
    const colors = [_][4]u8{ .{ 10, 20, 30, 255 }, .{ 255, 64, 188, 128 } };
    for (colors) |color| {
        const frame = try backend.beginRendering();
        errdefer gpu_backend.testing.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = try canvas.target(), .clear_value = .{ .float = linearClear(color) } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        capture.copy(gpu, frame, try canvas.target());
        try backend.endRendering();
        try backend.submit();
        capture.finish(std.testing.io, gpu, true);
    }
    try std.testing.expectEqual(@as(u64, 2), capture.presented);

    var rgba: [3 * 2 * 4]u8 = undefined;
    for (0..size.width * size.height) |pixel| rgba[pixel * 4 ..][0..4].* = colors[1];
    var expected: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer expected.deinit();
    try utils.png.writeRgba8(std.testing.allocator, &expected.writer, size.width, size.height, &rgba, .fast);
    const first_path = try std.fs.path.join(std.testing.allocator, &.{ root, "frame-000001.png" });
    defer std.testing.allocator.free(first_path);
    const written = try readTestFile(first_path);
    defer std.testing.allocator.free(written);
    try std.testing.expectEqualSlices(u8, expected.written(), written);
    const second_path = try std.fs.path.join(std.testing.allocator, &.{ root, "frame-000002.png" });
    defer std.testing.allocator.free(second_path);
    try std.testing.expectError(error.FileNotFound, readTestFile(second_path));
}

// A headless run at a Retina display's scale: a window of 3 by 2 points answers as it would on a
// display of scale 2 — its framebuffer 6 by 4 pixels, its window size the points, its content scale 2 —
// and its target is the framebuffer's size. At 1.5 a size rounds: 5 by 3 points are 7.5 by 4.5, so 8 by 5.
test "a headless canvas at a content scale is its window's points times it in pixels, and answers the scale" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(1));
    const gpu = backend.gpuContext();
    var retina = try CanvasOffscreen.init(gpu, .{ .width = 3, .height = 2 }, 2);
    defer retina.deinit();
    const canvas = retina.canvas();
    try std.testing.expectEqual(math.Size2Du{ .width = 6, .height = 4 }, try canvas.framebufferSize());
    try std.testing.expectEqual(math.Size2Du{ .width = 3, .height = 2 }, try canvas.windowSize());
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 2 }, try canvas.contentScale());
    try std.testing.expectEqual(math.Size2Du{ .width = 6, .height = 4 }, try (try canvas.target()).findSize(gpu));
    // The pointer's screen coordinates scale to pixels as on a Retina display.
    try std.testing.expectEqual(math.Vec2f{ .x = 2, .y = 4 }, try canvas.pixelAt(.{ .x = 1, .y = 2 }));
    var between = try CanvasOffscreen.init(gpu, .{ .width = 5, .height = 3 }, 1.5);
    defer between.deinit();
    try std.testing.expectEqual(math.Size2Du{ .width = 8, .height = 5 }, try between.canvas().framebufferSize());
}

/// The PNG of a `size` image every pixel of which is `color`, in RGBA order, stored as `compression`.
fn expectPngOf(path: []const u8, size: math.Size2Du, color: [4]u8, compression: utils.png.Compression) !void {
    const rgba = try std.testing.allocator.alloc(u8, size.width * size.height * 4);
    defer std.testing.allocator.free(rgba);
    for (0..size.width * size.height) |pixel| rgba[pixel * 4 ..][0..4].* = color;
    var expected: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer expected.deinit();
    try utils.png.writeRgba8(std.testing.allocator, &expected.writer, size.width, size.height, rgba, compression);
    const written = try readTestFile(path);
    defer std.testing.allocator.free(written);
    try std.testing.expectEqualSlices(u8, expected.written(), written);
}

// A run drawing only its captures (`EGG9_HEADLESS_DRAW=captures`) of ten frames, capturing every third,
// the app asking for a capture in the fourth frame's update: it draws the third, the fourth (asked
// before it draws), the sixth, the ninth and the tenth (the last), each a color of its own, and renders
// nothing between. The run's files keep the numbers a run drawing every frame gives them — the first
// the third frame's, the third the ninth's — and the ask's file is the fourth frame's.
test "a headless run drawing its captures draws the frames captured and the last, and their files keep their numbers" {
    const backend = try gpu_backend.testing.device(gpu_backend.testing.headless(3));
    const gpu = backend.gpuContext();
    const size: math.Size2Du = .{ .width = 2, .height = 2 };
    var offscreen = try CanvasOffscreen.init(gpu, size, 1);
    defer offscreen.deinit();
    const canvas = offscreen.canvas();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    var environ: std.process.Environ.Map = .init(std.testing.allocator);
    defer environ.deinit();
    try environ.put(Capture.Run.directory_variable, root);
    try environ.put(Capture.Run.every_variable, "3");
    // Stored as they are: the files below are the uncompressed PNGs, asked and the run's alike.
    try environ.put(Capture.compression_variable, "none");
    var capture = try Capture.init(std.testing.allocator, std.testing.io, &environ);
    defer capture.deinit(gpu);
    const asked = try std.fs.path.join(std.testing.allocator, &.{ root, "asked.png" });
    defer std.testing.allocator.free(asked);

    const frames = 10;
    var rendered: [frames]bool = @splat(false);
    for (1..frames + 1) |number| {
        // The fourth frame's update asks for the next frame presented: the fourth, drawn after it.
        if (number == 4) capture.ask(.{ .path = asked });
        if (!capture.isDrawn(.captures, number == frames)) {
            capture.countUndrawn();
            continue;
        }
        rendered[number - 1] = true;
        const frame = try backend.beginRendering();
        errdefer gpu_backend.testing.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = try canvas.target(), .clear_value = .{ .float = linearClear(frameColor(number)) } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        capture.copy(gpu, frame, try canvas.target());
        try backend.endRendering();
        try backend.submit();
        capture.finish(std.testing.io, gpu, true);
    }
    try std.testing.expectEqualSlices(bool, &.{ false, false, true, true, false, true, false, false, true, true }, &rendered);
    try std.testing.expectEqual(@as(u64, frames), capture.presented);

    for ([_]struct { []const u8, usize }{ .{ "frame-000001.png", 3 }, .{ "frame-000002.png", 6 }, .{ "frame-000003.png", 9 }, .{ "asked.png", 4 } }) |entry| {
        const path = try std.fs.path.join(std.testing.allocator, &.{ root, entry[0] });
        defer std.testing.allocator.free(path);
        try expectPngOf(path, size, frameColor(entry[1]), .none);
    }
    // The tenth frame is drawn as the last, and no capture is due on it.
    const fourth = try std.fs.path.join(std.testing.allocator, &.{ root, "frame-000004.png" });
    defer std.testing.allocator.free(fourth);
    try std.testing.expectError(error.FileNotFound, readTestFile(fourth));
}

/// A color of the `number`th frame's own, RGBA: four distinct channels, none another frame's.
fn frameColor(number: usize) [4]u8 {
    const n: u8 = @intCast(number);
    return .{ 20 * n, 255 - 20 * n, 7 * n, 255 };
}
