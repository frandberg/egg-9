const math = @import("math");
const keys = @import("keys.zig");

/// A key by its physical position. See `keys.zig`.
pub const Key = keys.Key;
pub const KeyAction = keys.KeyAction;
pub const MouseButton = keys.MouseButton;
pub const Modifiers = keys.Modifiers;

/// The polled input an app or a hosted game reads: held state, this frame's edges, the cursor and the
/// wheel. Read-only — `InputState` is the fold that fills it, and whoever feeds that decides what a
/// reader sees.
///
/// **No `setCursorMode`.** It used to forward to `WindowSystem.Context.setCursorMode`, so callers had
/// "one place to look" — but it was a second spelling of that call, nothing used it, and it took a
/// window handle, which a game hosted by an editor does not have. Changing the cursor acts on a
/// window, so it stays with whoever owns the window.
const Input = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// Held right now. For continuous action — movement, a held fire button.
pub fn isKeyDown(self: Input, key: Key) bool {
    return self.vtab.isKeyDown(self.ctx, key);
}

/// Went down during *this* frame. For one-shot action — a jump should fire once, not every frame
/// the key is held. Auto-repeat does not count as a press.
pub fn wasKeyPressed(self: Input, key: Key) bool {
    return self.vtab.wasKeyPressed(self.ctx, key);
}

/// Came up during this frame.
pub fn wasKeyReleased(self: Input, key: Key) bool {
    return self.vtab.wasKeyReleased(self.ctx, key);
}

pub fn isMouseButtonDown(self: Input, button: MouseButton) bool {
    return self.vtab.isMouseButtonDown(self.ctx, button);
}

pub fn wasMouseButtonPressed(self: Input, button: MouseButton) bool {
    return self.vtab.wasMouseButtonPressed(self.ctx, button);
}

/// Cursor position from the window's top-left, in screen coordinates — not pixels on a high-DPI
/// display; see `WindowSystem.Context.windowSize`. Meaningless under `CursorMode.captured`,
/// where the cursor has no position — read `cursorDelta` instead.
pub fn cursorPosition(self: Input) math.Vec2f {
    return self.vtab.cursorPosition(self.ctx);
}

/// How far the cursor moved during this frame. The right thing to read for mouse-look, and the only
/// meaningful one when the cursor is captured.
pub fn cursorDelta(self: Input) math.Vec2f {
    return self.vtab.cursorDelta(self.ctx);
}

/// Scroll accumulated during this frame. `y` is the usual wheel axis.
pub fn scrollDelta(self: Input) math.Vec2f {
    return self.vtab.scrollDelta(self.ctx);
}

/// Modifiers as of the last key or button event.
pub fn modifiers(self: Input) Modifiers {
    return self.vtab.modifiers(self.ctx);
}

pub const VTab = struct {
    isKeyDown: *const fn (*anyopaque, Key) bool,
    wasKeyPressed: *const fn (*anyopaque, Key) bool,
    wasKeyReleased: *const fn (*anyopaque, Key) bool,
    isMouseButtonDown: *const fn (*anyopaque, MouseButton) bool,
    wasMouseButtonPressed: *const fn (*anyopaque, MouseButton) bool,
    cursorPosition: *const fn (*anyopaque) math.Vec2f,
    cursorDelta: *const fn (*anyopaque) math.Vec2f,
    scrollDelta: *const fn (*anyopaque) math.Vec2f,
    modifiers: *const fn (*anyopaque) Modifiers,
};
