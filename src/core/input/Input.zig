//! The polled input an app reads: held state, this frame's edges, the cursor and the wheel.
//! Read-only — a view of an `InputState`, the fold that fills it, valid while that is; whoever feeds
//! the fold decides what a reader sees.
//!
//! Changing the cursor acts on a window, so it is not here: an app asks its canvas
//! (`WindowSystem.Canvas.setCursorMode`).

const math = @import("math");
const vocabulary = @import("keys.zig");
const InputState = @import("InputState.zig");

/// A key by its physical position. See `keys.zig`.
pub const Key = vocabulary.Key;
pub const KeyAction = vocabulary.KeyAction;
pub const MouseButton = vocabulary.MouseButton;
pub const Modifiers = vocabulary.Modifiers;
/// A game's input as the actions it names — move, attack, pause — bound to keys and buttons as data.
/// See `actions.zig`.
pub const Actions = @import("actions.zig").Actions;

const Input = @This();

state: *const InputState,

/// Held right now. For continuous action — movement, a held fire button.
pub fn isKeyDown(self: Input, key: Key) bool {
    return self.state.keys_down[@backingInt(key)];
}

/// Went down during *this* frame. For one-shot action — a jump should fire once, not every frame
/// the key is held. Auto-repeat does not count as a press.
pub fn wasKeyPressed(self: Input, key: Key) bool {
    return self.state.keys_pressed[@backingInt(key)];
}

/// Came up during this frame.
pub fn wasKeyReleased(self: Input, key: Key) bool {
    return self.state.keys_released[@backingInt(key)];
}

/// Whether any of `keys` is held — one action bound to several keys, arrows and WASD alike.
pub fn isAnyDown(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.isKeyDown(key)) return true;
    return false;
}

/// Whether any of `keys` went down this frame.
pub fn wasAnyPressed(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.wasKeyPressed(key)) return true;
    return false;
}

/// Whether any of `keys` came up this frame.
pub fn wasAnyReleased(self: Input, keys: []const Key) bool {
    for (keys) |key| if (self.wasKeyReleased(key)) return true;
    return false;
}

pub fn isMouseButtonDown(self: Input, button: MouseButton) bool {
    return self.state.buttons_down[@backingInt(button)];
}

pub fn wasMouseButtonPressed(self: Input, button: MouseButton) bool {
    return self.state.buttons_pressed[@backingInt(button)];
}

/// Came up during this frame.
pub fn wasMouseButtonReleased(self: Input, button: MouseButton) bool {
    return self.state.buttons_released[@backingInt(button)];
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
