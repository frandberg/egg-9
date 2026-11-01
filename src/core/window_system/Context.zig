//! The window system a host runs on: it makes windows and answers for their sizes, cursor and the
//! clipboard. An app is not handed this: it draws on the canvases its host provides (`Canvas`) and
//! reaches the clipboard through `Clipboard`.

const math = @import("math");
const window = @import("window.zig");
const cursor = @import("cursor.zig");

const Context = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// What the window system's calls fail with: one set for the interface, as the device's is
/// (`core.boundary`). A window system's own errors past these — a platform's refusal to make a window
/// or a cursor — arrive as `error.Unexpected`, their names logged where they happened.
pub const Error = error{ OutOfMemory, WindowNotFound, Unexpected };

/// The handle is minted by the window system, which keeps the window.
pub fn createWindow(self: Context, spec: window.Spec) Error!window.Handle {
    return try self.vtab.create_window(self.ctx, spec);
}

pub fn destroyWindow(self: Context, handle: window.Handle) void {
    self.vtab.destroy_window(self.ctx, handle);
}

/// Show, hide, or capture the cursor for a window.
///
/// An app asks its canvas instead (`Canvas.setCursorMode`), which its host answers with this — or,
/// for a canvas inside its own UI, does not.
pub fn setCursorMode(self: Context, handle: window.Handle, mode: cursor.CursorMode) Error!void {
    try self.vtab.set_cursor_mode(self.ctx, handle, mode);
}

/// The window's drawable area in **pixels** — what a surface, a swapchain and any render target that
/// fills the window are sized in. `WindowSpec.size` is in screen coordinates, so on a high-DPI display
/// sizing a target from the spec gives a half-resolution image; size it from this instead.
pub fn framebufferSize(self: Context, handle: window.Handle) Error!math.Size2Du {
    return try self.vtab.framebuffer_size(self.ctx, handle);
}

/// The window's size in **screen coordinates** — the space cursor positions are reported in, and
/// what `WindowSpec.size` asked for. Equal to `framebufferSize` except on a high-DPI display.
pub fn windowSize(self: Context, handle: window.Handle) Error!math.Size2Du {
    return try self.vtab.window_size(self.ctx, handle);
}

/// The display's scale for this window: 2 on a typical Retina display, 1.25 or 1.5 on a scaled
/// Windows desktop. What text and UI measured in points multiply by to stay the same physical size
/// and render sharp. Not always `framebufferSize / windowSize`: Windows and X11 report a scale while
/// keeping screen coordinates equal to pixels.
pub fn contentScale(self: Context, handle: window.Handle) Error!math.Vec2f {
    return try self.vtab.content_scale(self.ctx, handle);
}

/// Change the pointer's shape while it is over `handle`.
pub fn setCursorShape(self: Context, handle: window.Handle, shape: cursor.CursorShape) Error!void {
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
    create_window: *const fn (*anyopaque, window.Spec) Error!window.Handle,
    destroy_window: *const fn (*anyopaque, window.Handle) void,
    set_cursor_mode: *const fn (*anyopaque, window.Handle, cursor.CursorMode) Error!void,
    framebuffer_size: *const fn (*anyopaque, window.Handle) Error!math.Size2Du,
    window_size: *const fn (*anyopaque, window.Handle) Error!math.Size2Du,
    content_scale: *const fn (*anyopaque, window.Handle) Error!math.Vec2f,
    set_cursor_shape: *const fn (*anyopaque, window.Handle, cursor.CursorShape) Error!void,
    clipboard_text: *const fn (*anyopaque, window.Handle) ?[:0]const u8,
    set_clipboard_text: *const fn (*anyopaque, window.Handle, [:0]const u8) void,
};
