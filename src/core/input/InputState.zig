const std = @import("std");
const math = @import("math");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Input = @import("Input.zig");

const Key = WindowSystem.Key;
const MouseButton = WindowSystem.MouseButton;
const Modifiers = WindowSystem.Modifiers;
const Event = WindowSystem.Event;

/// The polled input state, folded from the window system's event stream, and the `Input` that reads it.
///
/// **A fold, not a query**: the window system exposes no "is this key down", so held state cannot be
/// asked for, only accumulated from events. The runtime keeps one for the app (`ctx.input()`).
///
/// **In `core`, not the runtime, so a host can keep its own.** An editor hosting a game folds only the
/// events meant for the game — not the keys typed into a text field — into a second one and hands the
/// game its `input()`. The fold is the same either way; only who feeds it differs.
const InputState = @This();

const key_count = std.meta.fieldNames(Key).len;
const button_count = std.meta.fieldNames(MouseButton).len;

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

/// The `Input` an app or a hosted game reads. Valid while this state is; it holds a pointer to it.
pub fn input(self: *InputState) Input {
    return .{ .ctx = self, .vtab = &vtab };
}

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
                // Only a key that was held comes *up*. A release with no press before it — the key went
                // down while this state was not being fed, as for a key typed into an editor's text
                // field while it hosts a game — is not an edge: a game reading it would act on a key
                // the player never pressed for it (a jump cut short).
                .release => {
                    if (self.keys_down[index]) self.keys_released[index] = true;
                    self.keys_down[index] = false;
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

/// Whether an input consumer beneath another — a game under an editor's UI, a scene under ImGui —
/// receives `event`, given whether it has the keyboard and the pointer this frame.
///
/// **Only what starts something is held back: presses, repeats, typed text, button presses and the
/// wheel.** A release, a cursor move, a focus change and every window-level event always pass. A
/// release held back would leave a key down beneath for good — pressed while the game had the
/// keyboard, released after a click on a panel — and a cursor held back would jump when it came back.
/// A consumer sees a release it never saw the press of only as "not held", which this fold makes no
/// edge.
///
/// **One rule for every host.** It was written twice: `Gui.captures`, for what ImGui keeps from a
/// scene beneath it, and the editor's routing of events to the game it plays. The two disagreed only on
/// window-level events, which a fold ignores anyway.
pub fn forwards(event: Event, keyboard: bool, pointer: bool) bool {
    return switch (event) {
        .key => |key| key.action == .release or keyboard,
        .char_input => keyboard,
        .mouse_button => |button| button.action == .release or pointer,
        .scrolled => pointer,
        .cursor_moved, .window_focus_changed, .window_quit, .window_resized, .window_content_scale_changed => true,
    };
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

const vtab = Input.VTab{
    .isKeyDown = &struct {
        fn f(ctx: *anyopaque, key: Key) bool {
            return from(ctx).isKeyDown(key);
        }
    }.f,
    .wasKeyPressed = &struct {
        fn f(ctx: *anyopaque, key: Key) bool {
            return from(ctx).wasKeyPressed(key);
        }
    }.f,
    .wasKeyReleased = &struct {
        fn f(ctx: *anyopaque, key: Key) bool {
            return from(ctx).wasKeyReleased(key);
        }
    }.f,
    .isMouseButtonDown = &struct {
        fn f(ctx: *anyopaque, button: MouseButton) bool {
            return from(ctx).isMouseButtonDown(button);
        }
    }.f,
    .wasMouseButtonPressed = &struct {
        fn f(ctx: *anyopaque, button: MouseButton) bool {
            return from(ctx).wasMouseButtonPressed(button);
        }
    }.f,
    .cursorPosition = &struct {
        fn f(ctx: *anyopaque) math.Vec2f {
            return from(ctx).cursor_position;
        }
    }.f,
    .cursorDelta = &struct {
        fn f(ctx: *anyopaque) math.Vec2f {
            return from(ctx).cursor_delta;
        }
    }.f,
    .scrollDelta = &struct {
        fn f(ctx: *anyopaque) math.Vec2f {
            return from(ctx).scroll_delta;
        }
    }.f,
    .modifiers = &struct {
        fn f(ctx: *anyopaque) Modifiers {
            return from(ctx).modifiers;
        }
    }.f,
};

fn from(ctx: *anyopaque) *InputState {
    return @ptrCast(@alignCast(ctx));
}

const test_window: WindowSystem.WindowHandle = .{ .value = 1 };

fn keyEvent(key: Key, action: WindowSystem.KeyAction) Event {
    return .{ .key = .{ .window = test_window, .key = key, .action = action, .mods = .{} } };
}

test "a press is an edge for one frame and held until released, through the Input it hands out" {
    var state: InputState = .{};
    const in = state.input();

    state.beginFrame();
    state.apply(keyEvent(.space, .press));
    try std.testing.expect(in.wasKeyPressed(.space));
    try std.testing.expect(in.isKeyDown(.space));

    // The next frame: still held, no longer a press.
    state.beginFrame();
    try std.testing.expect(!in.wasKeyPressed(.space));
    try std.testing.expect(in.isKeyDown(.space));

    state.beginFrame();
    state.apply(keyEvent(.space, .release));
    try std.testing.expect(in.wasKeyReleased(.space));
    try std.testing.expect(!in.isKeyDown(.space));
}

test "auto-repeat is not a press" {
    var state: InputState = .{};
    state.apply(keyEvent(.a, .press));
    state.beginFrame();
    state.apply(keyEvent(.a, .repeat));
    try std.testing.expect(!state.wasKeyPressed(.a));
    try std.testing.expect(state.isKeyDown(.a));
}

test "losing focus releases every held key exactly once" {
    var state: InputState = .{};
    state.apply(keyEvent(.left, .press));
    state.apply(.{ .mouse_button = .{ .window = test_window, .button = .left, .action = .press, .mods = .{} } });

    state.beginFrame();
    state.apply(.{ .window_focus_changed = .{ .window = test_window, .focused = false } });
    try std.testing.expect(state.wasKeyReleased(.left));
    try std.testing.expect(!state.isKeyDown(.left));
    try std.testing.expect(!state.isMouseButtonDown(.left));
    // A key that was not held does not come up.
    try std.testing.expect(!state.wasKeyReleased(.right));

    // The real release arriving later is not a second edge.
    state.beginFrame();
    state.apply(keyEvent(.left, .release));
    try std.testing.expect(!state.wasKeyReleased(.left));
}

test "a release with no press before it is not an edge" {
    var state: InputState = .{};
    state.apply(keyEvent(.space, .release));
    try std.testing.expect(!state.wasKeyReleased(.space));
    try std.testing.expect(!state.isKeyDown(.space));
}

test "the first cursor event sets the position without a delta" {
    var state: InputState = .{};
    state.apply(.{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 300, .y = 200 } } });
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, state.cursor_delta);
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 200 }, state.input().cursorPosition());

    state.beginFrame();
    state.apply(.{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 310, .y = 195 } } });
    try std.testing.expectEqual(math.Vec2f{ .x = 10, .y = -5 }, state.input().cursorDelta());
}

fn buttonEvent(action: WindowSystem.KeyAction) Event {
    return .{ .mouse_button = .{ .window = test_window, .button = .left, .action = action, .mods = .{} } };
}

test "presses, repeats and text pass only to a consumer with the keyboard" {
    for ([_]Event{ keyEvent(.space, .press), keyEvent(.space, .repeat), .{ .char_input = .{ .window = test_window, .codepoint = 'w' } } }) |event| {
        try std.testing.expect(forwards(event, true, false));
        try std.testing.expect(!forwards(event, false, true));
    }
}

test "button presses and the wheel pass only to a consumer with the pointer" {
    for ([_]Event{ buttonEvent(.press), .{ .scrolled = .{ .window = test_window, .delta = .{ .x = 0, .y = 1 } } } }) |event| {
        try std.testing.expect(forwards(event, false, true));
        try std.testing.expect(!forwards(event, true, false));
    }
}

test "releases, cursor moves and focus changes always pass" {
    const always = [_]Event{
        keyEvent(.space, .release),
        buttonEvent(.release),
        .{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 10, .y = 20 } } },
        .{ .window_focus_changed = .{ .window = test_window, .focused = false } },
    };
    for (always) |event| try std.testing.expect(forwards(event, false, false));
}
