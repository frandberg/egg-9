//! The polled input state, folded from the window system's event stream, and the `Input` that reads
//! it. A fold, not a query: the window system exposes no "is this key down", so held state is
//! accumulated from events.
//!
//! Whatever runs an app keeps one for it (`application.Hosted`): `apply` each event meant for the app,
//! and `beginFrame` after each step. A host may keep its own — an editor hosting a game folds only the
//! events meant for the game into one, not the keys typed into a text field, and hands the game its
//! `input()`.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const WindowSystem = @import("../window_system/window_system.zig");
const Input = @import("Input.zig");

const Key = Input.Key;
const MouseButton = Input.MouseButton;
const Modifiers = Input.Modifiers;
const Gamepad = Input.Gamepad;
const Event = WindowSystem.Event;

const InputState = @This();

const key_count = std.meta.fieldNames(Key).len;
const button_count = std.meta.fieldNames(MouseButton).len;

/// Held right now. Survives across frames.
keys_down: [key_count]bool = @splat(false),
/// Changed during this frame. Cleared before each frame's events are applied, which is what makes
/// the edge queries describe the frame the app is in.
keys_pressed: [key_count]bool = @splat(false),
keys_released: [key_count]bool = @splat(false),

buttons_down: [button_count]bool = @splat(false),
buttons_pressed: [button_count]bool = @splat(false),
buttons_released: [button_count]bool = @splat(false),

cursor_position: math.Vec2f = .{ .x = 0, .y = 0 },
cursor_delta: math.Vec2f = .{ .x = 0, .y = 0 },
scroll_delta: math.Vec2f = .{ .x = 0, .y = 0 },
modifiers: Modifiers = .{},

/// Each gamepad connected, in the order it connected, and each that went during this frame — kept
/// until the next so its buttons' releases are read — at most one more for each that can be connected.
pads: utils.BoundedArray(Pad, 2 * Gamepad.max_connected) = .{},
/// The handles of the pads still connected, in the order they connected: what `Input.gamepads` hands
/// out.
connected: utils.BoundedArray(Gamepad.Handle, Gamepad.max_connected) = .{},

/// True once the first cursor event has arrived. Without it the first frame reports a delta all the
/// way from the origin to wherever the pointer is, which as a mouse-look input is a violent snap.
cursor_seen: bool = false,

/// One gamepad's state, as keys' is: held buttons, this frame's edges and the axes.
pub const Pad = struct {
    handle: Gamepad.Handle,
    info: Gamepad.Info,
    /// False for the rest of the frame it went in.
    connected: bool = true,
    down: std.EnumSet(Gamepad.Button) = .empty,
    pressed: std.EnumSet(Gamepad.Button) = .empty,
    released: std.EnumSet(Gamepad.Button) = .empty,
    axes: std.EnumArray(Gamepad.Axis, f32) = .initFill(0),
    /// The axes as this frame began, so a stick has edges as a button does.
    axes_before: std.EnumArray(Gamepad.Axis, f32) = .initFill(0),

    /// Every button up, each that was held released, and the axes at rest.
    fn releaseEverything(pad: *Pad) void {
        pad.released.setUnion(pad.down);
        pad.down = .empty;
        pad.axes = .initFill(0);
    }
};

/// The pad `handle` names, connected or gone during this frame; `null` for one never connected, or
/// gone before it.
pub fn findPad(self: *const InputState, handle: Gamepad.Handle) ?*const Pad {
    for (self.pads.constSlice()) |*pad| if (pad.handle.eql(handle)) return pad;
    return null;
}

fn findPadMut(self: *InputState, handle: Gamepad.Handle) ?*Pad {
    for (self.pads.slice()) |*pad| if (pad.handle.eql(handle)) return pad;
    return null;
}

/// The `Input` an app reads: a view of this state, valid while it is.
pub fn input(self: *const InputState) Input {
    return .{ .state = self };
}

/// Clear what only describes one frame. Must run *before* the frame's events are applied: do it
/// afterwards and every edge query and delta reads a frame late, which looks exactly like input lag.
pub fn beginFrame(self: *InputState) void {
    self.keys_pressed = @splat(false);
    self.keys_released = @splat(false);
    self.buttons_pressed = @splat(false);
    self.buttons_released = @splat(false);
    self.cursor_delta = .{ .x = 0, .y = 0 };
    self.scroll_delta = .{ .x = 0, .y = 0 };
    var index: usize = 0;
    while (index < self.pads.len) {
        const pad = &self.pads.slice()[index];
        if (!pad.connected) {
            _ = self.pads.orderedRemove(index);
            continue;
        }
        pad.pressed = .empty;
        pad.released = .empty;
        pad.axes_before = pad.axes;
        index += 1;
    }
}

pub fn apply(self: *InputState, event: Event) void {
    switch (event) {
        .key => |key_event| {
            const index = @backingInt(key_event.key);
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
            const index = @backingInt(button_event.button);
            self.modifiers = button_event.mods;
            switch (button_event.action) {
                .press => {
                    self.buttons_down[index] = true;
                    self.buttons_pressed[index] = true;
                },
                // As for a key: only a button that was held comes up.
                .release => {
                    if (self.buttons_down[index]) self.buttons_released[index] = true;
                    self.buttons_down[index] = false;
                },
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
        .gamepad_connected => |connected| self.connectPad(connected.gamepad, connected.info),
        .gamepad_disconnected => |gone| {
            const pad = self.findPadMut(gone.gamepad) orelse return;
            if (!pad.connected) return;
            // Released rather than cleared, as on losing focus: each held button comes up once.
            pad.releaseEverything();
            pad.connected = false;
            for (self.connected.constSlice(), 0..) |handle, index| {
                if (handle.eql(gone.gamepad)) {
                    _ = self.connected.orderedRemove(index);
                    break;
                }
            }
        },
        .gamepad_button => |button_event| {
            const pad = self.findPadMut(button_event.gamepad) orelse return;
            if (!pad.connected) return;
            switch (button_event.action) {
                .press => {
                    pad.down.insert(button_event.button);
                    pad.pressed.insert(button_event.button);
                },
                // As for a key: only a button that was held comes up.
                .release => {
                    if (pad.down.contains(button_event.button)) pad.released.insert(button_event.button);
                    pad.down.remove(button_event.button);
                },
                .repeat => {},
            }
        },
        .gamepad_axis => |axis_event| {
            const pad = self.findPadMut(axis_event.gamepad) orelse return;
            if (pad.connected) pad.axes.set(axis_event.axis, axis_event.value);
        },
        .window_quit, .window_resized, .window_content_scale_changed, .char_input => {},
    }
}

/// A pad connected, unless it already is — a host replaying the pads it holds to an app it starts. Past
/// `Gamepad.max_connected` it is not held, and its events are ignored.
fn connectPad(self: *InputState, handle: Gamepad.Handle, info: Gamepad.Info) void {
    if (self.findPad(handle) != null) return;
    if (self.connected.len == Gamepad.max_connected) return;
    if (self.pads.len == self.pads.buffer.len) {
        // Full with pads gone this frame: the oldest of them is forgotten a frame early.
        for (self.pads.constSlice(), 0..) |pad, index| {
            if (!pad.connected) {
                _ = self.pads.orderedRemove(index);
                break;
            }
        }
    }
    self.pads.append(.{ .handle = handle, .info = info }) catch unreachable; // at most `max_connected` are connected, and room was made
    self.connected.append(handle) catch unreachable; // checked above
}

/// Which devices an input consumer has this frame (`forwards`).
pub const Holds = struct {
    keyboard: bool,
    pointer: bool,
    gamepads: bool,
};

/// Whether an input consumer beneath another — a game under an editor's UI, a scene under ImGui —
/// receives `event`, given which devices it has this frame.
///
/// **Only what starts something is held back: presses, repeats, typed text, button presses — a
/// mouse's or a gamepad's — and the wheel.** A release, a cursor move, a stick's move, a focus change,
/// a gamepad coming or going and every window-level event always pass. A release held back would leave
/// a key down beneath for good — pressed while the game had the keyboard, released after a click on a
/// panel — and a cursor or a stick held back would jump when it came back. A consumer sees a release
/// it never saw the press of only as "not held", which this fold makes no edge. Every host that routes
/// input between layers decides by this (`imgui.Gui.captures` does).
pub fn forwards(event: Event, holds: Holds) bool {
    return switch (event) {
        .key => |key| key.action == .release or holds.keyboard,
        .char_input => holds.keyboard,
        .mouse_button => |button| button.action == .release or holds.pointer,
        .scrolled => holds.pointer,
        .gamepad_button => |button| button.action == .release or holds.gamepads,
        .cursor_moved, .window_focus_changed, .window_quit, .window_resized, .window_content_scale_changed => true,
        .gamepad_connected, .gamepad_disconnected, .gamepad_axis => true,
    };
}

fn releaseEverythingHeld(self: *InputState) void {
    for (self.pads.slice()) |*pad| pad.releaseEverything();
    for (&self.keys_down, &self.keys_released) |*down, *released| {
        if (down.*) released.* = true;
        down.* = false;
    }
    for (&self.buttons_down, &self.buttons_released) |*down, *released| {
        if (down.*) released.* = true;
        down.* = false;
    }
}

const test_window: WindowSystem.WindowHandle = .{ .value = 1 };

fn keyEvent(key: Key, action: Input.KeyAction) Event {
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
    const in = state.input();
    state.apply(keyEvent(.a, .press));
    state.beginFrame();
    state.apply(keyEvent(.a, .repeat));
    try std.testing.expect(!in.wasKeyPressed(.a));
    try std.testing.expect(in.isKeyDown(.a));
}

test "losing focus releases every held key exactly once" {
    var state: InputState = .{};
    const in = state.input();
    state.apply(keyEvent(.left, .press));
    state.apply(.{ .mouse_button = .{ .window = test_window, .button = .left, .action = .press, .mods = .{} } });

    state.beginFrame();
    state.apply(.{ .window_focus_changed = .{ .window = test_window, .focused = false } });
    try std.testing.expect(in.wasKeyReleased(.left));
    try std.testing.expect(!in.isKeyDown(.left));
    try std.testing.expect(!in.isMouseButtonDown(.left));
    // A key that was not held does not come up.
    try std.testing.expect(!in.wasKeyReleased(.right));

    // The real release arriving later is not a second edge.
    state.beginFrame();
    state.apply(keyEvent(.left, .release));
    try std.testing.expect(!in.wasKeyReleased(.left));
}

test "a release with no press before it is not an edge" {
    var state: InputState = .{};
    state.apply(keyEvent(.space, .release));
    try std.testing.expect(!state.input().wasKeyReleased(.space));
    try std.testing.expect(!state.input().isKeyDown(.space));
}

test "a key set is down, pressed or released when any one of its keys is" {
    var state: InputState = .{};
    const in = state.input();
    const jump = [_]Key{ .space, .up, .w };

    state.beginFrame();
    state.apply(keyEvent(.up, .press));
    try std.testing.expect(in.wasAnyPressed(&jump));
    try std.testing.expect(in.isAnyDown(&jump));
    try std.testing.expect(!in.wasAnyReleased(&jump));
    try std.testing.expect(!in.isAnyDown(&.{ .left, .a }));

    state.beginFrame();
    state.apply(keyEvent(.up, .release));
    try std.testing.expect(in.wasAnyReleased(&jump));
    try std.testing.expect(!in.wasAnyPressed(&jump));
    try std.testing.expect(!in.isAnyDown(&jump));
}

test "the first cursor event sets the position without a delta" {
    var state: InputState = .{};
    state.apply(.{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 300, .y = 200 } } });
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, state.input().cursorDelta());
    try std.testing.expectEqual(math.Vec2f{ .x = 300, .y = 200 }, state.input().cursorPosition());

    state.beginFrame();
    state.apply(.{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 310, .y = 195 } } });
    try std.testing.expectEqual(math.Vec2f{ .x = 10, .y = -5 }, state.input().cursorDelta());
}

fn buttonEvent(action: Input.KeyAction) Event {
    return .{ .mouse_button = .{ .window = test_window, .button = .left, .action = action, .mods = .{} } };
}

test "presses, repeats and text pass only to a consumer with the keyboard" {
    for ([_]Event{ keyEvent(.space, .press), keyEvent(.space, .repeat), .{ .char_input = .{ .window = test_window, .codepoint = 'w' } } }) |event| {
        try std.testing.expect(forwards(event, .{ .keyboard = true, .pointer = false, .gamepads = false }));
        try std.testing.expect(!forwards(event, .{ .keyboard = false, .pointer = true, .gamepads = false }));
    }
}

test "button presses and the wheel pass only to a consumer with the pointer" {
    for ([_]Event{ buttonEvent(.press), .{ .scrolled = .{ .window = test_window, .delta = .{ .x = 0, .y = 1 } } } }) |event| {
        try std.testing.expect(forwards(event, .{ .keyboard = false, .pointer = true, .gamepads = false }));
        try std.testing.expect(!forwards(event, .{ .keyboard = true, .pointer = false, .gamepads = false }));
    }
}

fn padEvent(pad: Gamepad.Handle, button: Gamepad.Button, action: Input.KeyAction) Event {
    return .{ .gamepad_button = .{ .gamepad = pad, .button = button, .action = action } };
}

fn connect(state: *InputState, pad: Gamepad.Handle) void {
    state.apply(.{ .gamepad_connected = .{ .gamepad = pad, .info = .{ .family = .playstation } } });
}

test "a gamepad's button is an edge for one frame and held until released, apart from another pad's" {
    var state: InputState = .{};
    const in = state.input();
    const first: Gamepad.Handle = .{ .value = 7 };
    const second: Gamepad.Handle = .{ .value = 9 };
    connect(&state, first);
    connect(&state, second);
    try std.testing.expectEqualSlices(Gamepad.Handle, &.{ first, second }, in.gamepads());
    try std.testing.expectEqual(Gamepad.Family.playstation, in.gamepadInfo(first).?.family);

    state.beginFrame();
    state.apply(padEvent(first, .south, .press));
    try std.testing.expect(in.wasGamepadButtonPressed(first, .south));
    try std.testing.expect(in.isGamepadButtonDown(first, .south));
    try std.testing.expect(!in.isGamepadButtonDown(second, .south));

    state.beginFrame();
    try std.testing.expect(!in.wasGamepadButtonPressed(first, .south));
    try std.testing.expect(in.isGamepadButtonDown(first, .south));

    state.beginFrame();
    state.apply(padEvent(first, .south, .release));
    try std.testing.expect(in.wasGamepadButtonReleased(first, .south));
    try std.testing.expect(!in.isGamepadButtonDown(first, .south));

    // A release with no press before it is not an edge, as for a key.
    state.beginFrame();
    state.apply(padEvent(second, .east, .release));
    try std.testing.expect(!in.wasGamepadButtonReleased(second, .east));
}

test "a gamepad's axes read as reported, a stick as its two, zero for a pad not connected" {
    var state: InputState = .{};
    const in = state.input();
    const pad: Gamepad.Handle = .{ .value = 3 };
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_x, .value = 0.5 } });
    try std.testing.expectEqual(@as(f32, 0), in.gamepadAxis(pad, .left_x));

    connect(&state, pad);
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_x, .value = 0.5 } });
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_y, .value = -1 } });
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .right_trigger, .value = 0.25 } });
    try std.testing.expectEqual(math.Vec2f{ .x = 0.5, .y = -1 }, in.gamepadStick(pad, .left));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, in.gamepadStick(pad, .right));
    try std.testing.expectEqual(@as(f32, 0.25), in.gamepadAxis(pad, .right_trigger));
}

test "a gamepad that goes releases what it held once, in the frame it went, and is gone from the next" {
    var state: InputState = .{};
    const in = state.input();
    const pad: Gamepad.Handle = .{ .value = 4 };
    connect(&state, pad);
    state.apply(padEvent(pad, .north, .press));
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .right_x, .value = 1 } });

    state.beginFrame();
    state.apply(.{ .gamepad_disconnected = .{ .gamepad = pad } });
    try std.testing.expect(!in.isGamepadConnected(pad));
    try std.testing.expectEqual(@as(?Gamepad.Info, null), in.gamepadInfo(pad));
    try std.testing.expectEqual(@as(usize, 0), in.gamepads().len);
    try std.testing.expect(in.wasGamepadButtonReleased(pad, .north));
    try std.testing.expect(!in.isGamepadButtonDown(pad, .north));
    try std.testing.expectEqual(@as(f32, 0), in.gamepadAxis(pad, .right_x));

    // Its events after it went are nobody's.
    state.apply(padEvent(pad, .north, .press));
    try std.testing.expect(!in.isGamepadButtonDown(pad, .north));

    state.beginFrame();
    try std.testing.expect(!in.wasGamepadButtonReleased(pad, .north));
    try std.testing.expectEqual(@as(?*const Pad, null), state.findPad(pad));
}

test "losing focus releases every gamepad's held buttons once and rests its sticks" {
    var state: InputState = .{};
    const in = state.input();
    const pad: Gamepad.Handle = .{ .value = 5 };
    connect(&state, pad);
    state.apply(padEvent(pad, .left_shoulder, .press));
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_y, .value = 1 } });

    state.beginFrame();
    state.apply(.{ .window_focus_changed = .{ .window = test_window, .focused = false } });
    try std.testing.expect(in.wasGamepadButtonReleased(pad, .left_shoulder));
    try std.testing.expect(!in.isGamepadButtonDown(pad, .left_shoulder));
    try std.testing.expectEqual(@as(f32, 0), in.gamepadAxis(pad, .left_y));
    try std.testing.expect(!in.wasGamepadButtonReleased(pad, .south));
    try std.testing.expect(in.isGamepadConnected(pad));
}

test "a pad connected again is held once, and past the most connected none is held" {
    var state: InputState = .{};
    const in = state.input();
    for (0..Gamepad.max_connected) |index| connect(&state, .{ .value = @intCast(index) });
    connect(&state, .{ .value = 0 });
    try std.testing.expectEqual(@as(usize, Gamepad.max_connected), in.gamepads().len);

    const extra: Gamepad.Handle = .{ .value = 100 };
    connect(&state, extra);
    try std.testing.expect(!in.isGamepadConnected(extra));

    // One going makes room within the frame, every pad gone kept with it till the next.
    state.apply(.{ .gamepad_disconnected = .{ .gamepad = .{ .value = 2 } } });
    connect(&state, extra);
    try std.testing.expect(in.isGamepadConnected(extra));
    try std.testing.expectEqual(@as(usize, Gamepad.max_connected), in.gamepads().len);
}

test "gamepad presses pass only to a consumer with the gamepads; releases, sticks and connections always" {
    const pad: Gamepad.Handle = .{ .value = 1 };
    try std.testing.expect(forwards(padEvent(pad, .south, .press), .{ .keyboard = false, .pointer = false, .gamepads = true }));
    try std.testing.expect(!forwards(padEvent(pad, .south, .press), .{ .keyboard = true, .pointer = true, .gamepads = false }));
    const always = [_]Event{
        padEvent(pad, .south, .release),
        .{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_x, .value = 1 } },
        .{ .gamepad_connected = .{ .gamepad = pad, .info = .{} } },
        .{ .gamepad_disconnected = .{ .gamepad = pad } },
    };
    for (always) |event| try std.testing.expect(forwards(event, .{ .keyboard = false, .pointer = false, .gamepads = false }));
}

test "releases, cursor moves and focus changes always pass" {
    const always = [_]Event{
        keyEvent(.space, .release),
        buttonEvent(.release),
        .{ .cursor_moved = .{ .window = test_window, .position = .{ .x = 10, .y = 20 } } },
        .{ .window_focus_changed = .{ .window = test_window, .focused = false } },
    };
    for (always) |event| try std.testing.expect(forwards(event, .{ .keyboard = false, .pointer = false, .gamepads = false }));
}

test "a mouse button comes up for one frame, and only once it was held" {
    var state: InputState = .{};
    const in = state.input();
    const button = struct {
        fn event(action: Input.KeyAction) Event {
            return .{ .mouse_button = .{ .window = test_window, .button = .right, .action = action, .mods = .{} } };
        }
    }.event;

    state.apply(button(.release));
    try std.testing.expect(!in.wasMouseButtonReleased(.right));

    state.beginFrame();
    state.apply(button(.press));
    state.beginFrame();
    state.apply(button(.release));
    try std.testing.expect(in.wasMouseButtonReleased(.right));
    try std.testing.expect(!in.isMouseButtonDown(.right));

    state.beginFrame();
    try std.testing.expect(!in.wasMouseButtonReleased(.right));
}
