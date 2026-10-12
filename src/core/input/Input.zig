const math = @import("math");
const WindowSystem = @import("../window_system/WindowSystem.zig");

const Key = WindowSystem.Key;
const MouseButton = WindowSystem.MouseButton;
const Modifiers = WindowSystem.Modifiers;
const CursorMode = WindowSystem.CursorMode;
const WindowHandle = WindowSystem.WindowHandle;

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

pub fn setCursorMode(self: Input, window: WindowHandle, mode: CursorMode) !void {
    try self.vtab.setCursorMode(self.ctx, window, mode);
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
    setCursorMode: *const fn (*anyopaque, WindowHandle, CursorMode) anyerror!void,
};
