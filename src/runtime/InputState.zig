const std = @import("std");
const math = @import("math");
const core = @import("core");

const WindowSystem = core.WindowSystem;
const Key = WindowSystem.Key;
const MouseButton = WindowSystem.MouseButton;
const Modifiers = WindowSystem.Modifiers;
const Event = WindowSystem.Event;

const InputState = @This();

const key_count = @typeInfo(Key).@"enum".fields.len;
const button_count = @typeInfo(MouseButton).@"enum".fields.len;

/// Held right now. Survives across frames.
keys_down: [key_count]bool = @splat(false),
/// Changed during this frame. Cleared before each frame's events are drained, which is what makes
/// the edge queries describe the frame the app is actually in.
keys_pressed: [key_count]bool = @splat(false),
keys_released: [key_count]bool = @splat(false),

buttons_down: [button_count]bool = @splat(false),
buttons_pressed: [button_count]bool = @splat(false),

cursor_position: math.Vec2f = .{ .x = 0, .y = 0 },
cursor_delta: math.Vec2f = .{ .x = 0, .y = 0 },
scroll_delta: math.Vec2f = .{ .x = 0, .y = 0 },
modifiers: Modifiers = .{},

/// True once the first cursor event has arrived. Without it the first frame would report a delta all
/// the way from the origin to wherever the pointer happens to be, which as a mouse-look input is a
/// violent camera snap.
cursor_seen: bool = false,

/// Clear what only describes one frame. Must run *before* the frame's events are applied: do it
/// afterwards and every edge query and delta reads a frame late, which looks exactly like input lag.
pub fn beginFrame(self: *InputState) void {
    self.keys_pressed = @splat(false);
    self.keys_released = @splat(false);
    self.buttons_pressed = @splat(false);
    self.cursor_delta = .{ .x = 0, .y = 0 };
    self.scroll_delta = .{ .x = 0, .y = 0 };
}

pub fn apply(self: *InputState, event: Event) void {
    switch (event) {
        .key => |key_event| {
            const index = @intFromEnum(key_event.key);
            self.modifiers = key_event.mods;
            switch (key_event.action) {
                .press => {
                    self.keys_down[index] = true;
                    self.keys_pressed[index] = true;
                },
                .release => {
                    self.keys_down[index] = false;
                    self.keys_released[index] = true;
                },
                // Auto-repeat is not a fresh press: a held key would otherwise re-trigger one-shot
                // actions at the OS repeat rate.
                .repeat => {},
            }
        },
        .mouse_button => |button_event| {
            const index = @intFromEnum(button_event.button);
            self.modifiers = button_event.mods;
            switch (button_event.action) {
                .press => {
                    self.buttons_down[index] = true;
                    self.buttons_pressed[index] = true;
                },
                .release => self.buttons_down[index] = false,
                .repeat => {},
            }
        },
        .cursor_moved => |moved| {
            if (self.cursor_seen) {
                self.cursor_delta.x += moved.position.x - self.cursor_position.x;
                self.cursor_delta.y += moved.position.y - self.cursor_position.y;
            }
            self.cursor_position = moved.position;
            self.cursor_seen = true;
        },
        .scrolled => |scroll| {
            self.scroll_delta.x += scroll.delta.x;
            self.scroll_delta.y += scroll.delta.y;
        },
        .window_focus_changed => |focus| {
            // Nothing reports a key coming up while the window is unfocused, so without this a key
            // held at the moment focus is lost stays down forever. Released rather than merely
            // cleared, so an edge query sees it come up exactly once.
            if (!focus.focused) self.releaseEverythingHeld();
        },
        .window_quit, .window_resized, .window_content_scale_changed, .char_input => {},
    }
}

fn releaseEverythingHeld(self: *InputState) void {
    for (&self.keys_down, &self.keys_released) |*down, *released| {
        if (down.*) released.* = true;
        down.* = false;
    }
    self.buttons_down = @splat(false);
}

pub fn isKeyDown(self: *const InputState, key: Key) bool {
    return self.keys_down[@intFromEnum(key)];
}

pub fn wasKeyPressed(self: *const InputState, key: Key) bool {
    return self.keys_pressed[@intFromEnum(key)];
}

pub fn wasKeyReleased(self: *const InputState, key: Key) bool {
    return self.keys_released[@intFromEnum(key)];
}

pub fn isMouseButtonDown(self: *const InputState, button: MouseButton) bool {
    return self.buttons_down[@intFromEnum(button)];
}

pub fn wasMouseButtonPressed(self: *const InputState, button: MouseButton) bool {
    return self.buttons_pressed[@intFromEnum(button)];
}
