const math = @import("math");
const vocabulary = @import("keys.zig");
const InputState = @import("InputState.zig");

/// A key by its physical position. See `keys.zig`.
pub const Key = vocabulary.Key;
pub const KeyAction = vocabulary.KeyAction;
pub const MouseButton = vocabulary.MouseButton;
pub const Modifiers = vocabulary.Modifiers;

/// The polled input an app or a hosted applet reads: held state, this frame's edges, the cursor and the
/// wheel. Read-only — `InputState` is the fold that fills it, and whoever feeds that decides what a
/// reader sees.
///
/// **A view of an `InputState`, not an interface — a reversal.** It was a vtable of nine entries with
/// one implementation, kept on the argument that replays would want another. They do not: a replay
/// records the event stream and feeds it to an `InputState`, so the fold is what replays and this is
/// only how its result is read. Nine thunks stood between an applet and an array index.
///
/// **No `setCursorMode`.** It used to forward to `WindowSystem.Context.setCursorMode`, so callers had
/// "one place to look" — but it was a second spelling of that call, nothing used it, and it took a
/// window handle, which an applet hosted by an editor does not have. Changing the cursor acts on a
/// window, so it stays with whoever owns the window.
const Input = @This();

state: *const InputState,

/// Held right now. For continuous action — movement, a held fire button.
pub fn isKeyDown(self: Input, key: Key) bool {
    return self.state.keys_down[@intFromEnum(key)];
}

/// Went down during *this* frame. For one-shot action — a jump should fire once, not every frame
/// the key is held. Auto-repeat does not count as a press.
pub fn wasKeyPressed(self: Input, key: Key) bool {
    return self.state.keys_pressed[@intFromEnum(key)];
}

/// Came up during this frame.
pub fn wasKeyReleased(self: Input, key: Key) bool {
    return self.state.keys_released[@intFromEnum(key)];
}

/// Whether any of `keys` is held — one action bound to several keys, arrows and WASD alike. Every
/// applet with rebindable or doubled controls writes these three loops.
pub fn anyDown(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.isKeyDown(key)) return true;
    return false;
}

/// Whether any of `keys` went down this frame.
pub fn anyPressed(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.wasKeyPressed(key)) return true;
    return false;
}

/// Whether any of `keys` came up this frame.
pub fn anyReleased(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.wasKeyReleased(key)) return true;
    return false;
}

pub fn isMouseButtonDown(self: Input, button: MouseButton) bool {
    return self.state.buttons_down[@intFromEnum(button)];
}

pub fn wasMouseButtonPressed(self: Input, button: MouseButton) bool {
    return self.state.buttons_pressed[@intFromEnum(button)];
}

/// Cursor position from the window's top-left, in screen coordinates — not pixels on a high-DPI
/// display; see `WindowSystem.Context.windowSize`. Meaningless under `CursorMode.captured`,
/// where the cursor has no position — read `cursorDelta` instead.
pub fn cursorPosition(self: Input) math.Vec2f {
    return self.state.cursor_position;
}

/// How far the cursor moved during this frame. The right thing to read for mouse-look, and the only
/// meaningful one when the cursor is captured.
pub fn cursorDelta(self: Input) math.Vec2f {
    return self.state.cursor_delta;
}

/// Scroll accumulated during this frame. `y` is the usual wheel axis.
pub fn scrollDelta(self: Input) math.Vec2f {
    return self.state.scroll_delta;
}

/// Modifiers as of the last key or button event.
pub fn modifiers(self: Input) Modifiers {
    return self.state.modifiers;
}
