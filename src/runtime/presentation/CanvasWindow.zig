//! A canvas the runtime provides: the window it made for one canvas an app declared, and the surface it
//! made for that window — handed to the app as a `core.WindowSystem.Canvas` whose context is this, so
//! each entry knows its window and surface without looking them up.
//!
//! The canvas's id is the window's handle, so the events the window system reports for it name it
//! already. The runtime keeps one per canvas for as long as the app runs (`Runtime.windows`), which is
//! also the pairing that keeps each surface its window's size: a `SurfacePairs` list kept it once,
//! beside a table that held the same pairs.

const core = @import("core");
const math = @import("math");

const WindowSystem = core.WindowSystem;
const RenderTarget = core.rendering.RenderTarget;

const CanvasWindow = @This();

window_system: WindowSystem.Context,
window: WindowSystem.WindowHandle,
surface: core.Gpu.Surface.Handle,

/// This window as an app's canvas. It must stay where it is while the canvas is used.
pub fn canvas(self: *CanvasWindow) WindowSystem.Canvas {
    return .{ .id = self.window, .ctx = self, .vtab = &vtab };
}

const vtab = core.boundary.implement(WindowSystem.Canvas.VTab, .{
    .target = &target,
    .framebuffer_size = &framebufferSize,
    .window_size = &windowSize,
    .content_scale = &contentScale,
    .set_cursor_mode = &setCursorMode,
    .set_cursor_shape = &setCursorShape,
});

fn from(ctx: *anyopaque) *CanvasWindow {
    return @ptrCast(@alignCast(ctx));
}

fn target(ctx: *anyopaque) anyerror!RenderTarget {
    return .{ .surface = from(ctx).surface };
}

fn framebufferSize(ctx: *anyopaque) anyerror!math.Size2Du {
    const self = from(ctx);
    return self.window_system.framebufferSize(self.window);
}

fn windowSize(ctx: *anyopaque) anyerror!math.Size2Du {
    const self = from(ctx);
    return self.window_system.windowSize(self.window);
}

fn contentScale(ctx: *anyopaque) anyerror!math.Vec2f {
    const self = from(ctx);
    return self.window_system.contentScale(self.window);
}

fn setCursorMode(ctx: *anyopaque, mode: WindowSystem.CursorMode) anyerror!void {
    const self = from(ctx);
    return self.window_system.setCursorMode(self.window, mode);
}

fn setCursorShape(ctx: *anyopaque, shape: WindowSystem.CursorShape) anyerror!void {
    const self = from(ctx);
    return self.window_system.setCursorShape(self.window, shape);
}
