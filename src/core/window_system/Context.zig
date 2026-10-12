const std = @import("std");
const math = @import("math");
const Gpu = @import("../gpu/gpu.zig");
const window = @import("window.zig");
const event = @import("event.zig");
const input = @import("input.zig");

const Event = event.Event;

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

pub fn createWindow(self: Context, spec: window.Spec) !window.Handle {
    const handle = window.Handle.next();
    try self.vtab.create_window(self.ctx, handle, spec);
    return handle;
}

pub fn destroyWindow(self: Context, handle: window.Handle) void {
    self.vtab.destroy_window(self.ctx, handle);
}

/// Show, hide, or capture the cursor for a window.
///
/// Lives here rather than on `Input` because it acts on the window system, not on accumulated
/// state — but `Input.setCursorMode` forwards to it so callers have one place to look.
pub fn setCursorMode(self: Context, handle: window.Handle, mode: input.CursorMode) !void {
    try self.vtab.set_cursor_mode(self.ctx, handle, mode);
}

/// The window's drawable area in **pixels** — what a surface, a swapchain and any render target that
/// fills the window are sized in. `WindowSpec.size` is in screen coordinates, so on a high-DPI display
/// sizing a target from the spec gives a half-resolution image; size it from this instead.
pub fn framebufferSize(self: Context, handle: window.Handle) !math.Size2Du {
    return try self.vtab.framebuffer_size(self.ctx, handle);
}

/// The window's size in **screen coordinates** — the space cursor positions are reported in, and
/// what `WindowSpec.size` asked for. Equal to `framebufferSize` except on a high-DPI display.
pub fn windowSize(self: Context, handle: window.Handle) !math.Size2Du {
    return try self.vtab.window_size(self.ctx, handle);
}

/// The display's scale for this window: 2 on a typical Retina display, 1.25 or 1.5 on a scaled
/// Windows desktop. What text and UI measured in points multiply by to stay the same physical size
/// and render sharp. Not always `framebufferSize / windowSize`: Windows and X11 report a scale while
/// keeping screen coordinates equal to pixels.
pub fn contentScale(self: Context, handle: window.Handle) !math.Vec2f {
    return try self.vtab.content_scale(self.ctx, handle);
}

/// Change the pointer's shape while it is over `handle`.
pub fn setCursorShape(self: Context, handle: window.Handle, shape: input.CursorShape) !void {
    try self.vtab.set_cursor_shape(self.ctx, handle, shape);
}

/// The system clipboard's text, or `null` if it holds none. Valid until the next clipboard call on
/// this context — copy it to keep it.
///
/// Takes a window because some platforms (X11, Wayland) tie clipboard ownership to one; on the
/// others any window gives the same answer.
pub fn clipboardText(self: Context, handle: window.Handle) ?[:0]const u8 {
    return self.vtab.clipboard_text(self.ctx, handle);
}

pub fn setClipboardText(self: Context, handle: window.Handle, text: [:0]const u8) void {
    self.vtab.set_clipboard_text(self.ctx, handle, text);
}

pub const VTab = struct {
    create_window: *const fn (*anyopaque, window.Handle, window.Spec) anyerror!void,
    destroy_window: *const fn (*anyopaque, window.Handle) void,
    set_cursor_mode: *const fn (*anyopaque, window.Handle, input.CursorMode) anyerror!void,
    framebuffer_size: *const fn (*anyopaque, window.Handle) anyerror!math.Size2Du,
    window_size: *const fn (*anyopaque, window.Handle) anyerror!math.Size2Du,
    content_scale: *const fn (*anyopaque, window.Handle) anyerror!math.Vec2f,
    set_cursor_shape: *const fn (*anyopaque, window.Handle, input.CursorShape) anyerror!void,
    clipboard_text: *const fn (*anyopaque, window.Handle) ?[:0]const u8,
    set_clipboard_text: *const fn (*anyopaque, window.Handle, [:0]const u8) void,
};
