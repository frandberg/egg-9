//! The ImGui renderer against a real headless device: `zig build test-golden`.
//!
//! A fixed ImGui frame — filled rects, an alpha overlap, a clipped rect, a line of text — drawn by
//! `imgui_integration.Renderer` onto a readable offscreen target and read back. Probes check the
//! pixels whose values follow from the maths by hand; `references/imgui_{srgb,unorm}.png` catch the rest,
//! including the text, whose glyph pixels no probe could name.
//!
//! What it pins, each by a probe:
//! - vertices and indices pulled through the buffer address land where ImGui put them;
//! - ImGui's colours are display (sRGB) values, decoded before an sRGB output re-encodes them — a
//!   mid-grey must come back as itself through both kinds of output;
//! - blending happens in the output's space, so the overlap differs by output format, as derived;
//! - a clip rectangle becomes a scissor: the clipped rect's outside stays background;
//! - the frame read back is the one drawn, at depth 3, with a decoy in the other slots.
//!
//! ```
//!  64 x 64, ImGui coordinates = pixels (display scale 1).
//!  red    8..24  x 8..24       blue (half alpha) 16..32 x 16..32, over the red's corner
//!  grey  40..56  x 8..24       green 32..64 x 32..64, clipped to 40..48 x 40..48
//!  text at (4, 48)
//! ```

const std = @import("std");
const engine = @import("egg-9");
const vulkan = @import("vulkan_api");
const imgui = @import("imgui_integration");
const reference = @import("reference.zig");

const ig = imgui.ig;
const math = engine.math;
const Gpu = engine.Gpu;

const size = math.Size2Du{ .width = 64, .height = 64 };
/// One reference per output encoding, unlike the scene's single image: ImGui blends *on the output*,
/// so an overlap blended in linear (sRGB output) and in display bytes (unorm) are different pictures
/// by design — the probes derive both. The scene composites in its own linear target and only copies
/// to the output, which is why one image serves both of its formats.
fn referencePaths(srgb: bool) struct { []const u8, []const u8 } {
    return if (srgb)
        .{ "tests/rendering/references/imgui_srgb.png", "tests/rendering/references/imgui_srgb.actual.png" }
    else
        .{ "tests/rendering/references/imgui_unorm.png", "tests/rendering/references/imgui_unorm.actual.png" };
}

test "an ImGui frame renders as the reference through a hardware-sRGB output" {
    try expectFrame(1, .r8g8b8a8_srgb);
}

test "an ImGui frame renders as the reference through a unorm output" {
    try expectFrame(1, .r8g8b8a8_unorm);
}

test "the ImGui frame read back is the one drawn, at depth 3" {
    try expectFrame(3, .r8g8b8a8_srgb);
}

fn expectFrame(comptime frames: u32, output_format: Gpu.Format.Color) !void {
    const backend = try vulkan.testing.device(vulkan.testing.headless(frames));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = output_format }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    var renderer = try imgui.Renderer.init(allocator, gpu, output_desc.format.color, .{});
    defer renderer.deinit();

    for (0..frames) |frame_number| {
        const is_last = frame_number == frames - 1;
        ig.newFrame();
        if (is_last) drawFrame() else drawDecoy();
        ig.render();

        const frame = try backend.beginRendering();
        errdefer vulkan.testing.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        // The renderer draws over what is there, as it does over a presented scene; clear first so
        // the background is known.
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = output }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        try renderer.render(frame, ig.getDrawData().?, .{ .offscreen = output });
        if (is_last) try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try backend.endRendering();
        try backend.submit();
    }

    const pixels = try gpu.readbackBytes(readback);
    try expectProbes(pixels, output_format.isSrgb());
    const reference_path, const actual_path = referencePaths(output_format.isSrgb());
    try reference.expect(allocator, size, pixels, reference_path, actual_path);
}

test "an offscreen target drawn as an ImGui image shows the frame that rendered it, at depth 3" {
    try expectImage(3);
}

/// A scene rendered into a sampled offscreen target and shown with `addImage` — the editor's viewport.
///
/// Each frame clears the target, as a scene renders into it, then draws it as an image over a black
/// output. Earlier frames clear it to a magenta decoy in their own slots; only the last frame's colour
/// may come back. That catches a renderer that reads another frame slot's image (the id resolved
/// outside `offscreenTextureIndex`), and one that never moves the target out of its attachment layout
/// (left out of `sampled_targets`) on a driver that cares.
fn expectImage(comptime frames: u32) !void {
    const backend = try vulkan.testing.device(vulkan.testing.headless(frames));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = .r8g8b8a8_srgb }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    // In the output's encoding, as an image shown on it must be.
    const image = try gpu.createOffscreenTarget(.{ .size = .{ .width = 8, .height = 8 }, .format = .{ .color = .r8g8b8a8_srgb }, .sampled = true });
    defer gpu.destroyOffscreenTarget(image);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    var renderer = try imgui.Renderer.init(allocator, gpu, output_desc.format.color, .{});
    defer renderer.deinit();

    for (0..frames) |frame_number| {
        const is_last = frame_number == frames - 1;
        ig.newFrame();
        const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
        draw_list.addImage(.{ ._tex_data = null, ._tex_id = imgui.Renderer.offscreenTextureId(image) }, .{ .x = 8, .y = 8 }, .{ .x = 40, .y = 40 });
        ig.render();

        const frame = try backend.beginRendering();
        errdefer vulkan.testing.abandonFrame(backend);
        const cmd = try frame.commandBuffer();
        // The "scene": linear (1, 0.2158, 0) on the real frame, which encodes to (255, 128, 0).
        const scene_colour: [4]f32 = if (is_last) .{ 1, 0.2158, 0, 1 } else .{ 1, 0, 1, 1 };
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = image }, .clear_value = .{ .float = scene_colour } }},
            .depth_stencil_attachment = null,
            .size = .{ .width = 8, .height = 8 },
        });
        cmd.endRenderPass();
        try cmd.beginRenderPass(.{
            .color_attachments = &.{.{ .target = .{ .offscreen = output }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
            .depth_stencil_attachment = null,
            .size = size,
        });
        cmd.endRenderPass();
        try renderer.render(frame, ig.getDrawData().?, .{ .offscreen = output });
        if (is_last) try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try backend.endRendering();
        try backend.submit();
    }

    const pixels = try gpu.readbackBytes(readback);
    try expectPixels(pixels, &.{
        .{ .column = 24, .row = 24, .rgba = .{ 255, 128, 0, 255 }, .what = "the image shows this frame's scene" },
        .{ .column = 50, .row = 50, .rgba = .{ 0, 0, 0, 255 }, .what = "outside the image" },
    });
}

test "an app image is sampled with the app's filter: nearest keeps a texel boundary hard, linear blends it" {
    // Column 22 samples u = 14.5 / 32, a texel coordinate of 0.906 — under linear, 41% of the way to
    // the blue texel's centre, so purple. Nearest keeps it red, and column 25 blue.
    const nearest = try drawTwoTexels(.nearest);
    defer std.testing.allocator.free(nearest);
    try expectPixels(nearest, &.{
        .{ .column = 22, .row = 16, .rgba = .{ 255, 0, 0, 255 }, .what = "red, right up to the boundary" },
        .{ .column = 25, .row = 16, .rgba = .{ 0, 0, 255, 255 }, .what = "blue, right after it" },
    });
    // The default, so a renderer that ignored the option and always sampled nearest fails here.
    const linear = try drawTwoTexels(.linear);
    defer std.testing.allocator.free(linear);
    const blended = linear[(16 * size.width + 22) * 4 ..][0..4];
    try std.testing.expect(blended[0] > 0 and blended[0] < 255);
    try std.testing.expect(blended[2] > 0 and blended[2] < 255);
}

/// A 2x1 texture, red then blue, drawn 16 px a texel through a renderer sampling app images with
/// `filter`: the output's pixels, owned.
fn drawTwoTexels(filter: Gpu.Sampler.Filter) ![]u8 {
    const backend = try vulkan.testing.device(vulkan.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = .r8g8b8a8_srgb }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    // Two texels, red then blue.
    const texture = try gpu.createTexture(.{ .size = .{ .width = 2, .height = 1 }, .format = .r8g8b8a8_srgb });
    defer gpu.destroyTexture(texture);
    try gpu.uploadTextureSlice(texture, .{ .width = 2, .height = 1 }, &.{ 255, 0, 0, 255, 0, 0, 255, 255 });

    var renderer = try imgui.Renderer.init(allocator, gpu, output_desc.format.color, .{ .image_filter = filter });
    defer renderer.deinit();

    ig.newFrame();
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    // Each texel 16 px wide: columns 8..23 red, 24..39 blue.
    draw_list.addImage(.{ ._tex_data = null, ._tex_id = try renderer.textureId(texture) }, .{ .x = 8, .y = 8 }, .{ .x = 40, .y = 24 });
    ig.render();

    const frame = try backend.beginRendering();
    errdefer vulkan.testing.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = output }, .clear_value = .{ .float = .{ 0, 0, 0, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    cmd.endRenderPass();
    try renderer.render(frame, ig.getDrawData().?, .{ .offscreen = output });
    try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
    try backend.endRendering();
    try backend.submit();

    return allocator.dupe(u8, try gpu.readbackBytes(readback));
}

test "an output the UI is told to clear is cleared before it is drawn" {
    const backend = try vulkan.testing.device(vulkan.testing.headless(1));
    const gpu = backend.gpuContext();
    const allocator = std.testing.allocator;

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = .r8g8b8a8_srgb }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    // Linear (0, 0.2158, 1), which encodes to (0, 128, 255).
    var renderer = try imgui.Renderer.init(allocator, gpu, output_desc.format.color, .{ .clear_color = .{ .float = .{ 0, 0.2158, 1, 1 } } });
    defer renderer.deinit();

    ig.newFrame();
    rect(ig.getBackgroundDrawListEx(ig.getMainViewport()).?, 8, 8, 24, 24, rgba(255, 0, 0, 255));
    ig.render();

    const frame = try backend.beginRendering();
    errdefer vulkan.testing.abandonFrame(backend);
    const cmd = try frame.commandBuffer();
    // What a previous frame left there, which the clear must replace.
    try cmd.beginRenderPass(.{
        .color_attachments = &.{.{ .target = .{ .offscreen = output }, .clear_value = .{ .float = .{ 1, 0, 1, 1 } } }},
        .depth_stencil_attachment = null,
        .size = size,
    });
    cmd.endRenderPass();
    try renderer.render(frame, ig.getDrawData().?, .{ .offscreen = output });
    try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
    try backend.endRendering();
    try backend.submit();

    try expectPixels(try gpu.readbackBytes(readback), &.{
        .{ .column = 50, .row = 50, .rgba = .{ 0, 128, 255, 255 }, .what = "untouched by the UI: the clear colour" },
        .{ .column = 12, .row = 12, .rgba = .{ 255, 0, 0, 255 }, .what = "the UI drawn over the clear" },
    });
}

fn expectPixels(pixels: []const u8, probes: []const Probe) !void {
    var failures: usize = 0;
    for (probes) |probe| {
        const got = pixels[(probe.row * size.width + probe.column) * 4 ..][0..4];
        if (!reference.withinTolerance(got, &probe.rgba)) {
            failures += 1;
            std.debug.print("probe '{s}' at ({}, {}): got {any}, expected {any}\n", .{ probe.what, probe.column, probe.row, got.*, probe.rgba });
        }
    }
    if (failures > 0) return error.ProbeMismatch;
}

fn rgba(r: u8, g: u8, b: u8, a: u8) u32 {
    return @as(u32, a) << 24 | @as(u32, b) << 16 | @as(u32, g) << 8 | r;
}

fn rect(draw_list: *ig.DrawList, x0: f32, y0: f32, x1: f32, y1: f32, colour: u32) void {
    draw_list.addRectFilled(.{ .x = x0, .y = y0 }, .{ .x = x1, .y = y1 }, colour);
}

fn drawFrame() void {
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    rect(draw_list, 8, 8, 24, 24, rgba(255, 0, 0, 255));
    rect(draw_list, 16, 16, 32, 32, rgba(0, 0, 255, 128));
    rect(draw_list, 40, 8, 56, 24, rgba(128, 128, 128, 255));
    draw_list.pushClipRect(.{ .x = 40, .y = 40 }, .{ .x = 48, .y = 48 }, true);
    rect(draw_list, 32, 32, 64, 64, rgba(0, 255, 0, 255));
    draw_list.popClipRect();
    // Through the font atlas: the first frame's `WantCreate` is what creates it.
    draw_list.addText(.{ .x = 4, .y = 48 }, rgba(255, 255, 255, 255), "egg9");
}

/// Different geometry, for the slots the real frame must not be read from.
fn drawDecoy() void {
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    rect(draw_list, 0, 0, 64, 64, rgba(255, 0, 255, 255));
}

const Probe = struct { column: usize, row: usize, rgba: [4]u8, what: []const u8 };

/// Derived by hand. `srgb` says which output the frame went through, because blending happens in the
/// output's space: in linear on an sRGB target, in display values on a unorm one.
fn expectProbes(pixels: []const u8, srgb: bool) !void {
    const probes = [_]Probe{
        .{ .column = 2, .row = 2, .rgba = .{ 0, 0, 0, 255 }, .what = "background (the clear)" },
        .{ .column = 10, .row = 10, .rgba = .{ 255, 0, 0, 255 }, .what = "red rect alone" },
        // Alpha 128 is 0.502. Over black that is blue 0.502 — linear on an sRGB output, so it encodes
        // to 188; a byte on a unorm one, so 128.
        .{ .column = 30, .row = 30, .rgba = if (srgb) .{ 0, 0, 188, 255 } else .{ 0, 0, 128, 255 }, .what = "half blue over black (blend space)" },
        // Over red: (0.498, 0, 0.502). Linear on sRGB, both encode to 188; bytes on unorm, 127 and 128.
        .{ .column = 20, .row = 20, .rgba = if (srgb) .{ 188, 0, 188, 255 } else .{ 127, 0, 128, 255 }, .what = "half blue over red (blend space)" },
        // Mid-grey: decoded to 0.2158 linear and encoded back to 128. Without the decode an sRGB
        // output would read 128 as linear and encode it to 188.
        .{ .column = 48, .row = 16, .rgba = .{ 128, 128, 128, 255 }, .what = "display colour survives the output" },
        .{ .column = 44, .row = 44, .rgba = .{ 0, 255, 0, 255 }, .what = "clipped rect, inside the clip" },
        .{ .column = 36, .row = 36, .rgba = .{ 0, 0, 0, 255 }, .what = "clipped rect, outside the clip" },
        .{ .column = 60, .row = 60, .rgba = .{ 0, 0, 0, 255 }, .what = "clipped rect, far corner" },
    };
    var failures: usize = 0;
    for (probes) |probe| {
        const got = pixels[(probe.row * size.width + probe.column) * 4 ..][0..4];
        if (!reference.withinTolerance(got, &probe.rgba)) {
            failures += 1;
            std.debug.print("probe '{s}' at ({}, {}): got {any}, expected {any}\n", .{ probe.what, probe.column, probe.row, got.*, probe.rgba });
        }
    }
    if (failures > 0) return error.ProbeMismatch;
}

test "a frame the renderer cannot draw is refused by name: an output of another format, a user callback" {
    const backend = try vulkan.testing.device(vulkan.testing.headless(1));
    const gpu = backend.gpuContext();

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;

    const srgb = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_srgb } });
    defer gpu.destroyOffscreenTarget(srgb);
    const unorm = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } });
    defer gpu.destroyOffscreenTarget(unorm);
    var renderer = try imgui.Renderer.init(std.testing.allocator, gpu, .r8g8b8a8_srgb, .{});
    defer renderer.deinit();

    ig.newFrame();
    const draw_list = ig.getBackgroundDrawListEx(ig.getMainViewport()).?;
    rect(draw_list, 8, 8, 24, 24, rgba(255, 0, 0, 255));
    draw_list.addCallback(&struct {
        fn never(_: [*c]const ig.DrawList, _: [*c]const ig.DrawCmd) callconv(.c) void {}
    }.never);
    rect(draw_list, 32, 32, 48, 48, rgba(0, 255, 0, 255));
    ig.render();

    const frame = try backend.beginRendering();
    defer vulkan.testing.abandonFrame(backend);
    // Built for sRGB: a unorm output would get its colours decoded for an encode that never happens.
    try std.testing.expectError(error.OutputFormatChanged, renderer.render(frame, ig.getDrawData().?, .{ .offscreen = unorm }));
    try std.testing.expectError(error.ImGuiDrawCallbackUnsupported, renderer.render(frame, ig.getDrawData().?, .{ .offscreen = srgb }));
}

test "an ImGui texture in a format the renderer cannot upload is refused by name" {
    const backend = try vulkan.testing.device(vulkan.testing.headless(1));
    const gpu = backend.gpuContext();

    const context = ig.createContext(null).?;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 64, .y = 64 };
    io.display_framebuffer_scale = .{ .x = 1, .y = 1 };
    io.delta_time = 1.0 / 60.0;
    // A one-channel atlas: the renderer uploads RGBA32 alone.
    io.fonts.*.tex_desired_format = .alpha8;

    const output = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_srgb } });
    defer gpu.destroyOffscreenTarget(output);
    var renderer = try imgui.Renderer.init(std.testing.allocator, gpu, .r8g8b8a8_srgb, .{});
    defer renderer.deinit();

    ig.newFrame();
    ig.getBackgroundDrawListEx(ig.getMainViewport()).?.addText(.{ .x = 4, .y = 48 }, rgba(255, 255, 255, 255), "egg9");
    ig.render();

    const frame = try backend.beginRendering();
    defer vulkan.testing.abandonFrame(backend);
    try std.testing.expectError(error.UnsupportedImGuiTextureFormat, renderer.render(frame, ig.getDrawData().?, .{ .offscreen = output }));
}
