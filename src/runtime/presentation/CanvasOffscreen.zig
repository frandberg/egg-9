//! A canvas the runtime provides when it runs with no window system (headless): an offscreen color
//! target the size of the window the program gives the canvas at a content scale, handed to the app as
//! a `core.WindowSystem.Canvas` whose context is this. The app renders into it each frame as it would a
//! window's surface, and a capture copies it out (`Capture`).
//!
//! It answers as a window of that size on a display of that scale would: its window size the window's,
//! in points, its framebuffer the window's times the scale, in pixels, rounded — so a headless run at
//! scale 2 frames the world and draws the UI as a window on a Retina display does. It has no pointer, so the cursor's calls do nothing, and no window system to name
//! it in events — its id is minted here, as a panel's is. The runtime keeps one per canvas for as long
//! as the app runs (`Runtime.offscreens`).

const std = @import("std");
const core = @import("core");
const math = @import("math");

const Gpu = core.Gpu;
const WindowSystem = core.WindowSystem;
const RenderTarget = core.rendering.RenderTarget;

const CanvasOffscreen = @This();

gpu: Gpu.Context,
id: WindowSystem.WindowHandle,
target: Gpu.OffscreenTarget.Handle,
/// The target's size, in pixels.
size: math.Size2Du,
/// The window's size, in points.
window_size: math.Size2Du,
scale: f32,

/// The target's format: 8-bit sRGB in BGRA order, as a window's surface is, so a renderer encodes for
/// it as it would for a window and a capture's bytes are what a window would show.
pub const format: Gpu.Format.Color = .b8g8r8a8_srgb;

/// A canvas on `gpu` answering as a window of `window_size` points on a display of `scale`, its target
/// `window_size` times `scale` pixels, rounded, and made `readable`, so a capture can copy it out.
/// `scale` is positive.
pub fn init(gpu: Gpu.Context, window_size: math.Size2Du, scale: f32) Gpu.Context.Error!CanvasOffscreen {
    std.debug.assert(scale > 0);
    const size: math.Size2Du = .{
        .width = @intFromFloat(@round(@as(f32, @floatFromInt(window_size.width)) * scale)),
        .height = @intFromFloat(@round(@as(f32, @floatFromInt(window_size.height)) * scale)),
    };
    return .{
        .gpu = gpu,
        .id = .next(),
        .target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = format }, .readable = true }),
        .size = size,
        .window_size = window_size,
        .scale = scale,
    };
}

pub fn deinit(self: *CanvasOffscreen) void {
    self.gpu.destroyOffscreenTarget(self.target);
}

/// This target as an app's canvas. It must stay where it is while the canvas is used.
pub fn canvas(self: *CanvasOffscreen) WindowSystem.Canvas {
    return .{ .id = self.id, .ctx = self, .vtab = &vtab };
}

const vtab = core.boundary.implement(WindowSystem.Canvas.VTab, .{
    .target = &findTarget,
    .framebuffer_size = &findSize,
    .window_size = &findWindowSize,
    .content_scale = &contentScale,
    .set_cursor_mode = &setCursorMode,
    .set_cursor_shape = &setCursorShape,
});

fn from(ctx: *anyopaque) *CanvasOffscreen {
    return @ptrCast(@alignCast(ctx));
}

fn findTarget(ctx: *anyopaque) !RenderTarget {
    return .{ .offscreen = from(ctx).target };
}

fn findSize(ctx: *anyopaque) !math.Size2Du {
    return from(ctx).size;
}

fn findWindowSize(ctx: *anyopaque) !math.Size2Du {
    return from(ctx).window_size;
}

fn contentScale(ctx: *anyopaque) !math.Vec2f {
    const scale = from(ctx).scale;
    return .{ .x = scale, .y = scale };
}

fn setCursorMode(_: *anyopaque, _: WindowSystem.CursorMode) !void {}

fn setCursorShape(_: *anyopaque, _: WindowSystem.CursorShape) !void {}
