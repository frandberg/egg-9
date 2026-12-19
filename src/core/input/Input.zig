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
/// Gamepads: a connected pad's handle, its buttons and axes. See `gamepad.zig`.
pub const Gamepad = @import("gamepad.zig");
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

/// The gamepads connected, in the order they connected. Valid until the state is next fed.
pub fn gamepads(self: Input) []const Gamepad.Handle {
    return self.state.connected.constSlice();
}

/// Whether `pad` is connected — false from the frame it went in.
pub fn isGamepadConnected(self: Input, pad: Gamepad.Handle) bool {
    const found = self.state.findPad(pad) orelse return false;
    return found.connected;
}

/// What `pad` is, or `null` once it went.
pub fn gamepadInfo(self: Input, pad: Gamepad.Handle) ?Gamepad.Info {
    const found = self.state.findPad(pad) orelse return null;
    return if (found.connected) found.info else null;
}

/// Held right now. False for a pad not connected.
pub fn isGamepadButtonDown(self: Input, pad: Gamepad.Handle, button: Gamepad.Button) bool {
    const found = self.state.findPad(pad) orelse return false;
    return found.down.contains(button);
}

/// Went down during this frame.
pub fn wasGamepadButtonPressed(self: Input, pad: Gamepad.Handle, button: Gamepad.Button) bool {
    const found = self.state.findPad(pad) orelse return false;
    return found.pressed.contains(button);
}

/// Came up during this frame — a pad that went releases what it held, in the frame it went.
pub fn wasGamepadButtonReleased(self: Input, pad: Gamepad.Handle, button: Gamepad.Button) bool {
    const found = self.state.findPad(pad) orelse return false;
    return found.released.contains(button);
}

/// An axis as the pad reports it, no dead zone removed (`Gamepad.removeDeadZone`; `Actions` removes
/// one): a stick from -1 to 1, +y up, a trigger from 0 to 1. Zero for a pad not connected.
pub fn gamepadAxis(self: Input, pad: Gamepad.Handle, axis: Gamepad.Axis) f32 {
    const found = self.state.findPad(pad) orelse return 0;
    return found.axes.get(axis);
}

/// A stick's two axes together, as `gamepadAxis` reports them.
pub fn gamepadStick(self: Input, pad: Gamepad.Handle, stick: Gamepad.Stick) math.Vec2f {
    const axes = stick.axes();
    return .{ .x = self.gamepadAxis(pad, axes.x), .y = self.gamepadAxis(pad, axes.y) };
}
