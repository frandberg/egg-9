//! The system clipboard's text. A service of its own rather than part of an output: it is the
//! system's, so a host hands what it runs its own clipboard unchanged.
//!
//! A view of the window system, not an interface: there is one clipboard, and no host has reason to
//! answer it differently. It names a window only because some platforms (X11, Wayland) tie clipboard
//! ownership to one.

const WindowHandle = @import("window.zig").Handle;
const Context = @import("Context.zig");

const Clipboard = @This();

window_system: Context,
window: WindowHandle,

/// The clipboard's text, or `null` if it holds none. Valid until the next clipboard call — copy it to
/// keep it.
pub fn text(self: Clipboard) ?[:0]const u8 {
    return self.window_system.clipboardText(self.window);
}

pub fn setText(self: Clipboard, value: [:0]const u8) void {
    self.window_system.setClipboardText(self.window, value);
}
