//! The clipboard's text, as the host of an app provides it: the system's own where it runs on a window
//! system — the runtime's windows, the editor's — or the host's own where there is no system to own one,
//! as in a run with no window (headless), whose clipboard is kept in memory.
//!
//! An interface of two entries, each taking only its context, which knows what it reads: a window
//! system and the window some platforms (X11, Wayland) tie clipboard ownership to, or the host's own
//! store.

const Clipboard = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// The clipboard's text, or `null` if it holds none. Valid until the next clipboard call — copy it to
/// keep it.
pub fn text(self: Clipboard) ?[:0]const u8 {
    return self.vtab.text(self.ctx);
}

pub fn setText(self: Clipboard, value: [:0]const u8) void {
    self.vtab.set_text(self.ctx, value);
}

/// Neither entry fails: a clipboard that cannot be read reads as holding nothing, and one that cannot
/// be written is left as it was, each logged where it happened.
pub const VTab = struct {
    text: *const fn (*anyopaque) ?[:0]const u8,
    set_text: *const fn (*anyopaque, [:0]const u8) void,
};
