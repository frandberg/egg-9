//! A canvas over an offscreen target on the headless device: what a world renders onto in a test, where
//! the runtime would hand it a window's surface and the editor a panel's image.

const engine = @import("egg-9");

const math = engine.math;
const Gpu = engine.Gpu;
const WindowSystem = engine.WindowSystem;

const OffscreenCanvas = @This();

gpu: Gpu.Context,
image: Gpu.OffscreenTarget.Handle,
size: math.Size2Du,
id: WindowSystem.WindowHandle,

pub fn init(gpu: Gpu.Context, size: math.Size2Du) !OffscreenCanvas {
    return .{
        .gpu = gpu,
        .image = try gpu.createOffscreenTarget(.{ .size = size, .format = .{ .color = .r8g8b8a8_unorm } }),
        .size = size,
        .id = .next(),
    };
}

pub fn deinit(self: *OffscreenCanvas) void {
    self.gpu.destroyOffscreenTarget(self.image);
}

pub fn canvas(self: *OffscreenCanvas) WindowSystem.Canvas {
    return .{ .id = self.id, .ctx = self, .vtab = &vtab };
}

const vtab = engine.boundary.implement(WindowSystem.Canvas.VTab, .{
    .target = &findTarget,
    .framebuffer_size = &framebufferSize,
    .window_size = &framebufferSize,
    .content_scale = &contentScale,
    .set_cursor_mode = &setCursorMode,
    .set_cursor_shape = &setCursorShape,
});

fn from(ctx: *anyopaque) *OffscreenCanvas {
    return @ptrCast(@alignCast(ctx));
}

fn findTarget(ctx: *anyopaque) !engine.rendering.RenderTarget {
    return .{ .offscreen = from(ctx).image };
}

fn framebufferSize(ctx: *anyopaque) !math.Size2Du {
    return from(ctx).size;
}

fn contentScale(_: *anyopaque) !math.Vec2f {
    return .{ .x = 1, .y = 1 };
}

fn setCursorMode(_: *anyopaque, _: WindowSystem.CursorMode) !void {}

fn setCursorShape(_: *anyopaque, _: WindowSystem.CursorShape) !void {}
