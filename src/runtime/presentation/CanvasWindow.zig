//! A canvas the runtime provides: the window it made for one canvas an app declared, and the surface it
//! made for that window — handed to the app as a `core.WindowSystem.Canvas` whose context is this, so
//! each entry knows its window and surface without looking them up. The system clipboard through the
//! window as well (`clipboard`), which some platforms tie clipboard ownership to.
//!
//! The canvas's id is the window's handle, so the events the window system reports for it name it
//! already. The runtime keeps one per canvas for as long as the app runs (`Runtime.windows`), which is
//! also the pairing that keeps each surface its window's size.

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

/// The window system's clipboard, through this window. It must stay where it is while the clipboard is
/// used.
pub fn clipboard(self: *CanvasWindow) WindowSystem.Clipboard {
    return .{ .ctx = self, .vtab = &clipboard_vtab };
}

const clipboard_vtab: WindowSystem.Clipboard.VTab = .{ .text = &clipboardText, .set_text = &setClipboardText };

fn clipboardText(ctx: *anyopaque) ?[:0]const u8 {
    const self = from(ctx);
    return self.window_system.clipboardText(self.window);
}

fn setClipboardText(ctx: *anyopaque, value: [:0]const u8) void {
    const self = from(ctx);
    self.window_system.setClipboardText(self.window, value);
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

fn target(ctx: *anyopaque) !RenderTarget {
    return .{ .surface = from(ctx).surface };
}

fn framebufferSize(ctx: *anyopaque) !math.Size2Du {
    const self = from(ctx);
    return self.window_system.framebufferSize(self.window);
}

fn windowSize(ctx: *anyopaque) !math.Size2Du {
    const self = from(ctx);
    return self.window_system.windowSize(self.window);
}

fn contentScale(ctx: *anyopaque) !math.Vec2f {
    const self = from(ctx);
    return self.window_system.contentScale(self.window);
}

fn setCursorMode(ctx: *anyopaque, mode: WindowSystem.CursorMode) !void {
    const self = from(ctx);
    return self.window_system.setCursorMode(self.window, mode);
}

fn setCursorShape(ctx: *anyopaque, shape: WindowSystem.CursorShape) !void {
    const self = from(ctx);
    return self.window_system.setCursorShape(self.window, shape);
}
