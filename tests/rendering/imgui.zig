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

const c = imgui.c;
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

    const context = c.igCreateContext(null) orelse return error.ImGuiContextCreationFailed;
    defer c.igDestroyContext(context);
    const io = c.igGetIO_Nil();
    io.*.IniFilename = null;
    io.*.DisplaySize = .{ .x = 64, .y = 64 };
    io.*.DisplayFramebufferScale = .{ .x = 1, .y = 1 };
    io.*.DeltaTime = 1.0 / 60.0;

    const output_desc = Gpu.OffscreenTarget.Desc{ .size = size, .format = .{ .color = output_format }, .readable = true };
    const output = try gpu.createOffscreenTarget(output_desc);
    defer gpu.destroyOffscreenTarget(output);
    const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.readbackSize(output_desc.size, output_desc.format).?);
    defer gpu.destroyBuffer(readback);

    var renderer = try imgui.Renderer.init(allocator, gpu, .{ .offscreen = output }, .{});
    defer renderer.deinit();

    for (0..frames) |frame_number| {
        const is_last = frame_number == frames - 1;
        c.igNewFrame();
        if (is_last) drawFrame() else drawDecoy();
        c.igRender();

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
        try renderer.render(frame, c.igGetDrawData());
        if (is_last) try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try backend.endRendering();
        try backend.submit();
    }

    const pixels = try gpu.readbackBytes(readback);
    try expectProbes(pixels, output_format.isSrgb());
    const reference_path, const actual_path = referencePaths(output_format.isSrgb());
    try reference.expect(allocator, size, pixels, reference_path, actual_path);
}

fn rgba(r: u8, g: u8, b: u8, a: u8) u32 {
    return @as(u32, a) << 24 | @as(u32, b) << 16 | @as(u32, g) << 8 | r;
}

fn rect(draw_list: *c.ImDrawList, x0: f32, y0: f32, x1: f32, y1: f32, colour: u32) void {
    c.ImDrawList_AddRectFilled(draw_list, .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y1 }, colour, 0, 0);
}

fn drawFrame() void {
    const draw_list = c.igGetBackgroundDrawList(c.igGetMainViewport());
    rect(draw_list, 8, 8, 24, 24, rgba(255, 0, 0, 255));
    rect(draw_list, 16, 16, 32, 32, rgba(0, 0, 255, 128));
    rect(draw_list, 40, 8, 56, 24, rgba(128, 128, 128, 255));
    c.ImDrawList_PushClipRect(draw_list, .{ .x = 40, .y = 40 }, .{ .x = 48, .y = 48 }, true);
    rect(draw_list, 32, 32, 64, 64, rgba(0, 255, 0, 255));
    c.ImDrawList_PopClipRect(draw_list);
    // Through the font atlas: the first frame's `WantCreate` is what creates it.
    c.ImDrawList_AddText_Vec2(draw_list, .{ .x = 4, .y = 48 }, rgba(255, 255, 255, 255), "egg9", null);
}

/// Different geometry, for the slots the real frame must not be read from.
fn drawDecoy() void {
    const draw_list = c.igGetBackgroundDrawList(c.igGetMainViewport());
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
