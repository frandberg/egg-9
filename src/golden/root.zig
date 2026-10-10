//! Golden-image tests: `zig build test-golden`.
//!
//! One fixed scene, drawn through the engine's real render path — `BatchRenderer` into a
//! `SceneTarget`, `FullscreenPass` onto a readable offscreen output — on a headless device, read back
//! with `CommandBuffer.copyOffscreenTargetToBuffer`, and checked two ways:
//!
//! - **Probes**: a handful of pixels whose values are derived by hand in the comments beside them,
//!   independent of any file. These are what make the test able to fail on a fresh checkout: a
//!   reference generated from broken code would agree with that code, the probes would not.
//! - **The reference** (`references/scene.png`): every pixel, to `tolerance`. Catches what no probe
//!   names — a quad one pixel out, a texel bleeding across a boundary, a pass that stopped clearing.
//!
//! `EGG9_UPDATE_GOLDEN=1 zig build test-golden` rewrites the reference; look at it before committing.
//! On a mismatch the render is written beside the reference as `scene.actual.png`, which is ignored
//! by git.
//!
//! The scene is laid out so that what it pins is legible in the image itself:
//!
//! ```
//!  +-----------------+-----------------+   64 x 64, one world unit per pixel, origin centred.
//!  | orientation     | atlas sub-rect, |
//!  | R G             | plain and       |
//!  | B W             | rotated         |
//!  +-----------------+-----------------+
//!  | depth order:    | sRGB tint  |    |
//!  | blue far,       |            |    |
//!  | red near        |     green, yellow at equal z
//!  +-----------------+-----------------+
//! ```

const std = @import("std");
const engine = @import("egg-9");
const vulkan = @import("vulkan_api");
const config = @import("config");
const zigimg = @import("zigimg");

const math = engine.math;
const Graphics = engine.Graphics;

const size = math.Size2Du{ .width = 64, .height = 64 };
const reference_path = "src/golden/references/scene.png";
const actual_path = "src/golden/references/scene.actual.png";

/// Per channel, in 8-bit steps. Covers hardware sRGB encode against the shader's `pow`, fp16
/// rounding in the scene target, and blend precision across drivers. Small next to anything this
/// test exists to catch: a missing or doubled sRGB encode moves the tint quad by 70+, a swapped
/// blend order moves the overlap by ~50.
const tolerance = 2;

test "the scene renders as the reference, through a hardware-sRGB output" {
    try expectScene(1, .r8g8b8a8_srgb);
}

test "the scene renders as the reference, through a shader-encoded output" {
    // A unorm output makes `FullscreenPass` encode in `fullscreen.frag` instead. Every surface this
    // machine offers is sRGB, so this branch runs nowhere else; both must match the *same* image.
    try expectScene(1, .r8g8b8a8_unorm);
}

test "the readback is of the frame that drew the scene, at depth 3" {
    // Earlier slots hold a decoy frame. A copy that read the wrong slot's image returns the decoy.
    try expectScene(3, .r8g8b8a8_srgb);
}

fn expectScene(comptime frames: u32, output_format: Graphics.Format.Color) !void {
    const backend = try device(frames);
    const graphics = backend.graphicsContext();
    const allocator = std.testing.allocator;

    const fixtures = try Fixtures.init(graphics);
    defer fixtures.deinit(graphics);

    var scene = try engine.SceneTarget.init(graphics, .{ .size = size, .depth_format = .d32_sfloat });
    defer scene.deinit();
    var batch = try engine.BatchRenderer.init(allocator, graphics, &scene, .{});
    defer batch.deinit();

    const output_desc = Graphics.OffscreenTarget.Desc{ .size = size, .format = .{ .color = output_format }, .readable = true };
    const output = try graphics.createOffscreenTarget(output_desc);
    defer graphics.destroyOffscreenTarget(output);
    var blit = try engine.FullscreenPass.init(graphics, .{ .offscreen = output });
    defer blit.deinit();

    const readback = try graphics.createReadbackBuffer(Graphics.OffscreenTarget.readbackSize(output_desc.size, output_desc.format).?);
    defer graphics.destroyBuffer(readback);

    // One world unit per pixel, so every quad edge below falls on a pixel boundary and every texel
    // is sampled at its centre — which is what makes linear filtering exact here.
    const camera = engine.camera.Orthographic.init(.{ .projection = .{ .fixed_scale = 1.0 } });

    for (0..frames) |frame_number| {
        const is_last = frame_number == frames - 1;
        if (is_last) try drawScene(&batch, fixtures) else try drawDecoy(&batch, fixtures);

        const frame = try backend.beginRendering();
        errdefer backend.render_ctx.cancelFrame();
        try batch.render(frame, camera);
        try blit.render(frame, &scene);
        if (is_last) try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try backend.endRendering();
        try backend.submit();
    }

    const pixels = try graphics.readbackBytes(readback);
    try expectProbes(pixels);
    try expectReference(allocator, pixels);
}

/// The textures the scene samples, made in code rather than loaded: the point is to know every
/// texel's value exactly. All `_srgb`, like every colour texture an app loads, and every channel is
/// 0 or 255, which decode identically either way.
const Fixtures = struct {
    /// 1x1 white, for the quads that are all tint.
    solid: Graphics.Texture.Handle,
    /// 16x16 in four 8x8 quadrants: red, green / blue, white. Drawn 1:1, so a V flip swaps the rows
    /// and a U mirror swaps the columns — both of which a symmetric texture would hide.
    quadrants: Graphics.Texture.Handle,
    /// 32x16: a magenta decoy cell on the left, and on the right a cell in quadrants yellow, cyan /
    /// white, black. Sampling the decoy at all means the sub-rect was ignored.
    atlas: Graphics.Texture.Handle,

    const red = [4]u8{ 255, 0, 0, 255 };
    const green = [4]u8{ 0, 255, 0, 255 };
    const blue = [4]u8{ 0, 0, 255, 255 };
    const white = [4]u8{ 255, 255, 255, 255 };
    const yellow = [4]u8{ 255, 255, 0, 255 };
    const cyan = [4]u8{ 0, 255, 255, 255 };
    const black = [4]u8{ 0, 0, 0, 255 };
    const magenta = [4]u8{ 255, 0, 255, 255 };

    fn init(graphics: Graphics.Context) !Fixtures {
        const white_texture = try texture(graphics, 1, 1, struct {
            fn at(_: usize, _: usize) [4]u8 {
                return white;
            }
        }.at);
        errdefer graphics.destroyTexture(white_texture);

        const quadrants = try texture(graphics, 16, 16, struct {
            fn at(x: usize, y: usize) [4]u8 {
                return quadrant(x, y, 8, .{ red, green, blue, white });
            }
        }.at);
        errdefer graphics.destroyTexture(quadrants);

        const atlas = try texture(graphics, 32, 16, struct {
            fn at(x: usize, y: usize) [4]u8 {
                if (x < 16) return magenta;
                return quadrant(x - 16, y, 8, .{ yellow, cyan, white, black });
            }
        }.at);
        errdefer graphics.destroyTexture(atlas);

        // Uploads go through the transfer queue; the scene must not sample one before it lands. The
        // ticket is read *before* the flush: it names the next submission, so read after, it names one
        // that never comes and this spins forever.
        const ticket = graphics.pendingUploadTicket();
        try graphics.flushUploads();
        while (try graphics.completedUploads() < ticket) std.atomic.spinLoopHint();

        return .{ .solid = white_texture, .quadrants = quadrants, .atlas = atlas };
    }

    fn deinit(self: Fixtures, graphics: Graphics.Context) void {
        graphics.destroyTexture(self.atlas);
        graphics.destroyTexture(self.quadrants);
        graphics.destroyTexture(self.solid);
    }

    fn quadrant(x: usize, y: usize, half: usize, colours: [4][4]u8) [4]u8 {
        return colours[@as(usize, @intFromBool(y >= half)) * 2 + @intFromBool(x >= half)];
    }

    fn texture(graphics: Graphics.Context, comptime width: u32, comptime height: u32, comptime at: fn (usize, usize) [4]u8) !Graphics.Texture.Handle {
        var bytes: [width * height * 4]u8 = undefined;
        for (0..height) |y| for (0..width) |x| {
            bytes[(y * width + x) * 4 ..][0..4].* = at(x, y);
        };
        const handle = try graphics.createTexture(.{ .size = .{ .width = width, .height = height }, .format = .r8g8b8a8_srgb });
        errdefer graphics.destroyTexture(handle);
        try graphics.uploadTextureSlice(handle, .{ .size = .{ .width = width, .height = height } }, &bytes);
        return handle;
    }
};

fn quad(x: f32, y: f32, z: f32, side: f32) math.Transform2D {
    return .{ .translation = .{ .x = x, .y = y, .z = z }, .scale = .{ .x = side, .y = side }, .rotation = 0 };
}

/// Every quad in pixel units: a quad centred on (x, y) with side s covers columns `x + 32 - s/2`
/// onwards and rows `32 - y - s/2` onwards (row 0 is the top; +y is up in the world).
fn drawScene(batch: *engine.BatchRenderer, fixtures: Fixtures) !void {
    // Top left: the quadrant texture, 1:1. Columns 8..23, rows 8..23.
    try batch.draw(.{ .transform = quad(-16, 16, 0.5, 16), .texture = fixtures.quadrants });

    // Top right: the atlas's right-hand cell, once as packed and once as a rotated sprite.
    const right_cell = math.Rectf{ .origin = .{ .x = 0.5, .y = 0 }, .size = .{ .width = 0.5, .height = 1 } };
    // Columns 32..47, rows 8..23.
    try batch.draw(.{ .transform = quad(8, 16, 0.5, 16), .texture = fixtures.atlas, .source = right_cell });
    // Columns 48..63, rows 8..23.
    try batch.draw(.{ .transform = quad(24, 16, 0.5, 16), .texture = fixtures.atlas, .source = right_cell, .source_rotated = true });

    // Bottom left: two half-transparent quads, the *near* one handed over first. Blending is not
    // commutative, so the overlap's colour says which was drawn last. Red columns 12..27, rows
    // 44..59; blue columns 4..19, rows 36..51.
    try batch.draw(.{ .transform = quad(-12, -20, 0.25, 16), .texture = fixtures.solid, .tint = .{ .x = 1, .y = 0, .z = 0, .w = 0.5 } });
    try batch.draw(.{ .transform = quad(-20, -12, 0.75, 16), .texture = fixtures.solid, .tint = .{ .x = 0, .y = 0, .z = 1, .w = 0.5 } });

    // Bottom right: a flat linear tint, chosen so each channel encodes to near a whole byte. Columns
    // 32..47, rows 32..47.
    try batch.draw(.{ .transform = quad(8, -8, 0.5, 16), .texture = fixtures.solid, .tint = .{ .x = 0.314, .y = 0.153, .z = 0.107, .w = 1 } });

    // Bottom right corner: two opaque quads at *equal* depth, green handed over first. A stable sort
    // keeps that order and `less_or_equal` lets the second pass the depth test, so yellow wins the
    // overlap. Green columns 49..58, rows 49..58; yellow columns 54..63, rows 54..63.
    try batch.draw(.{ .transform = quad(22, -22, 0.5, 10), .texture = fixtures.solid, .tint = .{ .x = 0, .y = 1, .z = 0, .w = 1 } });
    try batch.draw(.{ .transform = quad(27, -27, 0.5, 10), .texture = fixtures.solid, .tint = .{ .x = 1, .y = 1, .z = 0, .w = 1 } });
}

/// Something visibly not the scene, for the slots the real frame must not be read from.
fn drawDecoy(batch: *engine.BatchRenderer, fixtures: Fixtures) !void {
    try batch.draw(.{ .transform = quad(0, 0, 0.5, 64), .texture = fixtures.atlas, .source = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0.5, .height = 1 } } });
}

const Probe = struct {
    column: usize,
    row: usize,
    rgba: [4]u8,
    what: []const u8,
};

/// Derived by hand, not read off a render. sRGB-encoded bytes, because the output is display-referred.
const probes = [_]Probe{
    // The clear colour, 0.1 linear: 255 * srgb(0.1) = 89.0.
    .{ .column = 1, .row = 1, .rgba = .{ 89, 89, 89, 255 }, .what = "background (BatchRenderer's clear)" },

    .{ .column = 10, .row = 10, .rgba = Fixtures.red, .what = "quadrant texture, top left" },
    .{ .column = 21, .row = 10, .rgba = Fixtures.green, .what = "quadrant texture, top right" },
    .{ .column = 10, .row = 21, .rgba = Fixtures.blue, .what = "quadrant texture, bottom left" },
    .{ .column = 21, .row = 21, .rgba = Fixtures.white, .what = "quadrant texture, bottom right" },

    .{ .column = 34, .row = 10, .rgba = Fixtures.yellow, .what = "atlas sub-rect, top left" },
    .{ .column = 45, .row = 10, .rgba = Fixtures.cyan, .what = "atlas sub-rect, top right" },
    .{ .column = 34, .row = 21, .rgba = Fixtures.white, .what = "atlas sub-rect, bottom left" },
    .{ .column = 45, .row = 21, .rgba = Fixtures.black, .what = "atlas sub-rect, bottom right" },

    // A sprite packed turned 90° clockwise is drawn turned back, anticlockwise: what the cell holds
    // at top right is shown at top left, and so on round.
    .{ .column = 50, .row = 10, .rgba = Fixtures.cyan, .what = "rotated sprite, top left" },
    .{ .column = 61, .row = 10, .rgba = Fixtures.black, .what = "rotated sprite, top right" },
    .{ .column = 50, .row = 21, .rgba = Fixtures.yellow, .what = "rotated sprite, bottom left" },
    .{ .column = 61, .row = 21, .rgba = Fixtures.white, .what = "rotated sprite, bottom right" },

    // Blue at half alpha over the 0.1 background: linear (0.05, 0.05, 0.55) → (63, 63, 196).
    .{ .column = 6, .row = 38, .rgba = .{ 63, 63, 196, 255 }, .what = "far quad alone" },
    // Red at half alpha over that: linear (0.525, 0.025, 0.275) → (192, 44, 143). Drawn in the order
    // they were handed over, it would be blue over red: (143, 44, 192).
    .{ .column = 15, .row = 47, .rgba = .{ 192, 44, 143, 255 }, .what = "near over far (farthest-first order)" },

    // (0.314, 0.153, 0.107) linear → (152.0, 109.0, 92.0). Encoded twice it would be about
    // (205, 172, 160); not at all, (80, 39, 27).
    .{ .column = 40, .row = 40, .rgba = .{ 152, 109, 92, 255 }, .what = "sRGB tint (encoded exactly once)" },

    .{ .column = 51, .row = 51, .rgba = .{ 0, 255, 0, 255 }, .what = "equal-depth pair, first alone" },
    .{ .column = 56, .row = 56, .rgba = .{ 255, 255, 0, 255 }, .what = "equal-depth pair, overlap (second wins)" },
};

fn expectProbes(pixels: []const u8) !void {
    var failures: usize = 0;
    for (probes) |probe| {
        const got = pixels[(probe.row * size.width + probe.column) * 4 ..][0..4];
        if (!withinTolerance(got, &probe.rgba)) {
            failures += 1;
            std.debug.print("probe '{s}' at ({}, {}): got {any}, expected {any}\n", .{ probe.what, probe.column, probe.row, got.*, probe.rgba });
        }
    }
    if (failures > 0) return error.ProbeMismatch;
}

fn expectReference(allocator: std.mem.Allocator, pixels: []const u8) !void {
    const io = std.testing.io;
    if (try std.testing.environ.containsUnempty(allocator, "EGG9_UPDATE_GOLDEN")) {
        try writePng(allocator, reference_path, pixels);
        std.debug.print("\nwrote {s}; look at it before committing\n", .{reference_path});
        return;
    }

    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var reference = zigimg.Image.fromFilePath(allocator, io, reference_path, &read_buffer) catch |err| {
        std.debug.print("\ncould not read {s} ({t}); run with EGG9_UPDATE_GOLDEN=1 to create it\n", .{ reference_path, err });
        return err;
    };
    defer reference.deinit(allocator);

    if (reference.width != size.width or reference.height != size.height or reference.pixels != .rgba32) {
        std.debug.print("\n{s} is {}x{} {t}, expected {}x{} rgba32\n", .{ reference_path, reference.width, reference.height, reference.pixels, size.width, size.height });
        return error.ReferenceShapeMismatch;
    }
    const expected = std.mem.sliceAsBytes(reference.pixels.rgba32);

    var mismatched: usize = 0;
    for (0..size.width * size.height) |index| {
        const got = pixels[index * 4 ..][0..4];
        const want = expected[index * 4 ..][0..4];
        if (withinTolerance(got, want)) continue;
        if (mismatched < 8) {
            std.debug.print("pixel ({}, {}): got {any}, reference {any}\n", .{ index % size.width, index / size.width, got.*, want.* });
        }
        mismatched += 1;
    }
    if (mismatched > 0) {
        try writePng(allocator, actual_path, pixels);
        std.debug.print("{} pixels differ from {s} by more than {}; this render is in {s}\n", .{ mismatched, reference_path, tolerance, actual_path });
        return error.ReferenceMismatch;
    }
}

fn withinTolerance(got: *const [4]u8, want: *const [4]u8) bool {
    for (got, want) |a, b| {
        if (@abs(@as(i16, a) - @as(i16, b)) > tolerance) return false;
    }
    return true;
}

fn writePng(allocator: std.mem.Allocator, path: []const u8, pixels: []const u8) !void {
    var image = try zigimg.Image.fromRawPixels(allocator, size.width, size.height, pixels, .rgba32);
    defer image.deinit(allocator);
    var write_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    try image.writeToFilePath(allocator, std.testing.io, path, &write_buffer, .{ .png = .{} });
}

/// A headless backend per frame depth, kept for the process. The same shape as
/// `src/vulkan/testing.zig`, which this cannot import: that file is internal to the `vulkan_api`
/// module, and the engine sits above it.
fn device(comptime frames: u32) !*vulkan.Backend(headless(frames)) {
    const Holder = struct {
        const State = struct {
            environ: std.process.Environ.Map,
            loader: vulkan.Loader,
            backend: vulkan.Backend(headless(frames)),
        };
        var state: ?*State = null;
        var failed = false;
    };
    if (Holder.failed) return error.SkipZigTest;
    if (Holder.state) |state| return &state.backend;

    const allocator = std.heap.page_allocator;
    const state = try allocator.create(Holder.State);
    errdefer allocator.destroy(state);
    state.environ = try std.testing.environ.createMap(allocator);
    state.loader = vulkan.Loader.init(null, .{ .portable = false, .dist = false }, allocator, state.environ.get("VULKAN_SDK")) catch |err| {
        Holder.failed = true;
        std.debug.print("\nSKIPPING golden tests: could not open a Vulkan library ({t}). On macOS, set VULKAN_SDK.\n", .{err});
        return error.SkipZigTest;
    };
    state.backend = try vulkan.Backend(headless(frames)).init(allocator, state.loader, null, &state.environ);
    Holder.state = state;
    return &state.backend;
}

fn headless(comptime frames: u32) config.VulkanConfig {
    return .{ .enable_rendering = true, .enable_presentation = false, .max_frames_in_flight = frames };
}
