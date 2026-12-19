//! A canvas the runtime provides when it runs with no window system (headless): an offscreen color
//! target the size of the window the program gives the canvas, handed to the app as a
//! `core.WindowSystem.Canvas` whose context is this. The app renders into it each frame as it would a
//! window's surface, and a capture copies it out (`Capture`).
//!
//! Its sizes are the target's: no display scales it, so its window size is its framebuffer size and its
//! content scale 1. It has no pointer, so the cursor's calls do nothing, and no window system to name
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
size: math.Size2Du,

/// The target's format: 8-bit sRGB in BGRA order, as a window's surface is, so a renderer encodes for
/// it as it would for a window and a capture's bytes are what a window would show.
pub const format: Gpu.Format.Color = .b8g8r8a8_srgb;

/// A canvas of `size` pixels on `gpu`: its target made `readable`, so a capture can copy it out.
pub fn init(gpu: Gpu.Context, size: math.Size2Du) Gpu.Context.Error!CanvasOffscreen {
    return .{
        .gpu = gpu,
        .id = .next(),
        .target = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = format }, .readable = true }),
        .size = size,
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
    .window_size = &findSize,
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

fn contentScale(_: *anyopaque) !math.Vec2f {
    return .{ .x = 1, .y = 1 };
}

fn setCursorMode(_: *anyopaque, _: WindowSystem.CursorMode) !void {}

fn setCursorShape(_: *anyopaque, _: WindowSystem.CursorShape) !void {}
