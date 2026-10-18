//! A place an app draws and reads its pointer from, as whoever runs the app provides it: a window and
//! its surface when the runtime runs it, a panel of the editor's UI when the editor plays it.
//!
//! **An interface, not the backend's window.** An app declares its outputs and never creates one, so
//! the same app runs under any host; each host implements this for what it really gives. That is a
//! second real implementation, as the editor's `Assets` overlay is, not a test fake — and nine
//! entries, not `Gpu.Context`'s forty.
//!
//! **`target` is asked for each frame, never kept.** A host may replace what is behind it — the
//! editor's panel makes a new offscreen target when it is resized — so a target held across frames
//! may name a destroyed image.

const math = @import("math");
const window = @import("window.zig");
const cursor = @import("cursor.zig");
const RenderTarget = @import("../renderer/render_target.zig").RenderTarget;

const Output = @This();

/// What this output's events name: an event whose `window` is this belongs to it. Unique per output
/// for as long as it lives — the runtime's window handle, or one its host minted.
id: window.Handle,
ctx: *anyopaque,
vtab: *const VTab,

/// What to render into this frame. `error.NoTarget` while the host has none to give — the editor's
/// panel before it has had a size — so a host calls an app's `onRender` only when every output it
/// declared has one.
pub fn target(self: Output) !RenderTarget {
    return self.vtab.target(self.ctx, self.id);
}

/// The drawable area in **pixels** — what `target` is sized in, and what a camera fitting its view
/// to the output needs.
pub fn framebufferSize(self: Output) !math.Size2Du {
    return self.vtab.framebuffer_size(self.ctx, self.id);
}

/// The size in **screen coordinates** — the space cursor positions arrive in. Equal to
/// `framebufferSize` except on a high-DPI display.
pub fn windowSize(self: Output) !math.Size2Du {
    return self.vtab.window_size(self.ctx, self.id);
}

/// The display's scale: what text and UI measured in points multiply by. Not always
/// `framebufferSize / windowSize` — see `WindowSystem.Context.contentScale`.
pub fn contentScale(self: Output) !math.Vec2f {
    return self.vtab.content_scale(self.ctx, self.id);
}

/// Show, hide or capture the pointer over this output.
pub fn setCursorMode(self: Output, mode: cursor.CursorMode) !void {
    return self.vtab.set_cursor_mode(self.ctx, self.id, mode);
}

/// The pointer's shape while it is over this output.
pub fn setCursorShape(self: Output, shape: cursor.CursorShape) !void {
    return self.vtab.set_cursor_shape(self.ctx, self.id, shape);
}

pub const VTab = struct {
    target: *const fn (*anyopaque, window.Handle) anyerror!RenderTarget,
    framebuffer_size: *const fn (*anyopaque, window.Handle) anyerror!math.Size2Du,
    window_size: *const fn (*anyopaque, window.Handle) anyerror!math.Size2Du,
    content_scale: *const fn (*anyopaque, window.Handle) anyerror!math.Vec2f,
    set_cursor_mode: *const fn (*anyopaque, window.Handle, cursor.CursorMode) anyerror!void,
    set_cursor_shape: *const fn (*anyopaque, window.Handle, cursor.CursorShape) anyerror!void,
};
