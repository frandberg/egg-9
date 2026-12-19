//! A game's input as the actions it names, not the keys it reads: `move`, `attack`, `pause`, each
//! bound to keys and mouse buttons by data, so the code says what the player does and the bindings
//! say how — and can be changed, by a settings screen or a file, without touching the code.
//!
//! ```zig
//! const Action = enum { move, attack, pause };
//! const Controls = engine.Input.Actions(Action);
//! const defaults: Controls.Bindings = .{
//!     .move = .vector(.{ .up = &.{ .key(.w), .pad(.dpad_up) }, .down = &.{ .key(.s), .pad(.dpad_down) },
//!                        .left = &.{ .key(.a), .pad(.dpad_left) }, .right = &.{ .key(.d), .pad(.dpad_right) },
//!                        .stick = .left }),
//!     .attack = .button(&.{ .key(.space), .mouse(.left), .pad(.south) }),
//!     .pause = .button(&.{ .key(.escape), .pad(.start) }),
//! };
//!
//! // Each step, over that step's `Input`:
//! const controls: Controls = .init(input, &self.bindings, .every);
//! if (controls.pressed(.attack)) ...
//! const walk = controls.vector(.move); // world-up is +y, never longer than 1
//! ```
//!
//! **Bindings are plain data, stored inline** (`utils.BoundedArray`), as authored data is: a copy is a
//! `memcpy`, nothing is owned, and a player's own set is a value the game keeps beside the defaults.
//! A binding is a key, a mouse button or a gamepad's button, and a vector may take a stick as well.
//!
//! **Players sharing a machine each read their own devices** (`Devices`): one player's view reads its
//! pad, and the keyboard and mouse or not; `.every` reads everything — any pad's south is the jump.
//!
//! **An action is a button or a vector.** A button is down while any of its bindings is; a vector is
//! four sets of bindings, one a direction, read as a `Vec2f`. Asking a button for a vector, or a
//! vector for an edge, still answers: a button's vector is zero, and a vector is down, pressed and
//! released as its directions together are, so "the player started moving" is `pressed(.move)`.
//!
//! What reaches the actions is the `Input` they read, so whatever decides what a game is fed — an
//! editor routing keys away from a text field, a UI that took a click — decides for its actions too.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const Input = @import("Input.zig");
const Gamepad = Input.Gamepad;

/// The actions of the enum `Action`: its `Bindings`, and the per-step view that answers for each.
pub fn Actions(comptime Action: type) type {
    if (@typeInfo(Action) != .@"enum") @compileError("an action set is an enum, not " ++ @typeName(Action));

    return struct {
        const Self = @This();

        /// One way to trigger an action: a key, by its position, a mouse button or a gamepad's button.
        pub const Binding = union(enum) {
            keyboard: Input.Key,
            mouse_button: Input.MouseButton,
            gamepad_button: Gamepad.Button,

            pub fn key(which: Input.Key) Binding {
                return .{ .keyboard = which };
            }

            pub fn mouse(which: Input.MouseButton) Binding {
                return .{ .mouse_button = which };
            }

            pub fn pad(which: Gamepad.Button) Binding {
                return .{ .gamepad_button = which };
            }

            pub fn eql(a: Binding, b: Binding) bool {
                return std.meta.eql(a, b);
            }
        };

        /// How many bindings one action, or one of a vector's directions, holds at most.
        pub const max_bindings = 4;
        /// The bindings of a button, or of one of a vector's directions.
        pub const Set = utils.BoundedArray(Binding, max_bindings);

        /// What an action is and what triggers it.
        pub const Control = union(enum) {
            /// A button: down while any of these bindings is — attack, use, pause.
            any_of: Set,
            /// A vector: four directions, each a set of bindings, and perhaps a stick — movement, aiming.
            directions: Directions,

            pub const Directions = struct {
                up: Set = .{},
                down: Set = .{},
                left: Set = .{},
                right: Set = .{},
                /// A gamepad's stick moving the vector too, its dead zone removed; whichever of it and
                /// the directions is longer is the vector.
                stick: ?Gamepad.Stick = null,
                dead_zone: Gamepad.DeadZone = .{},
            };

            /// A button triggered by any of `bindings`. Comptime, for a game's defaults; a set made at
            /// run time is built with `Set`'s own `append`.
            pub fn button(comptime bindings: []const Binding) Control {
                return .{ .any_of = set(bindings) };
            }

            /// A vector whose directions are each triggered by any of their bindings, and by a stick.
            pub fn vector(comptime directions: struct {
                up: []const Binding = &.{},
                down: []const Binding = &.{},
                left: []const Binding = &.{},
                right: []const Binding = &.{},
                stick: ?Gamepad.Stick = null,
                dead_zone: Gamepad.DeadZone = .{},
            }) Control {
                return .{ .directions = .{
                    .up = set(directions.up),
                    .down = set(directions.down),
                    .left = set(directions.left),
                    .right = set(directions.right),
                    .stick = directions.stick,
                    .dead_zone = directions.dead_zone,
                } };
            }

            fn set(comptime bindings: []const Binding) Set {
                if (bindings.len > max_bindings) {
                    @compileError(std.fmt.comptimePrint("at most {d} bindings an action or direction", .{max_bindings}));
                }
                return Set.fromSlice(bindings) catch unreachable;
            }
        };

        /// Every action's control: a field each, by the action's name, so a set missing one does not
        /// compile.
        pub const Bindings = std.enums.EnumFieldStruct(Action, Control, null);

        /// Which devices the actions read: all of them, or one player's — a gamepad, and the keyboard
        /// and mouse or not — so players sharing a machine each have their own view.
        pub const Devices = union(enum) {
            /// Every device: a gamepad's binding answers for any pad, a stick for the one pushed furthest.
            every,
            player: Player,

            pub const Player = struct {
                /// The player's pad, or none.
                gamepad: ?Gamepad.Handle,
                /// Whether the keyboard's and the mouse's bindings are the player's.
                keyboard_and_mouse: bool,
            };
        };

        input: Input,
        bindings: *const Bindings,
        devices: Devices,

        /// The actions as `input` has them this step, bound by `bindings`, read from `devices`. Each is
        /// read, never kept past the step.
        pub fn init(input: Input, bindings: *const Bindings, devices: Devices) Self {
            return .{ .input = input, .bindings = bindings, .devices = devices };
        }

        /// Held right now: any binding of a button, or of any of a vector's directions, or its stick
        /// outside its dead zone.
        pub fn down(self: Self, action: Action) bool {
            return switch (self.control(action).*) {
                .any_of => |*bindings| self.anyDown(bindings),
                .directions => |*directions| self.anyDown(&directions.up) or self.anyDown(&directions.down) or
                    self.anyDown(&directions.left) or self.anyDown(&directions.right) or
                    self.isStickOut(directions, .now),
            };
        }

        /// Started this step: down now, and none of its bindings was held before this step. A second
        /// key pressed while the first is held does not start the action again.
        pub fn pressed(self: Self, action: Action) bool {
            var any_pressed = false;
            var held_before = false;
            self.each(action, struct {
                fn visit(actions: Self, binding: Binding, pressed_now: *bool, held: *bool) void {
                    if (actions.wentDown(binding)) pressed_now.* = true else if (actions.isDown(binding)) held.* = true;
                }
            }.visit, .{ &any_pressed, &held_before });
            switch (self.control(action).*) {
                .any_of => {},
                .directions => |*directions| if (self.isStickOut(directions, .before)) {
                    held_before = true;
                } else if (self.isStickOut(directions, .now)) {
                    any_pressed = true;
                },
            }
            return any_pressed and !held_before;
        }

        /// Ended this step: one of its bindings came up, or its stick came back inside its dead zone,
        /// and none is still held.
        pub fn released(self: Self, action: Action) bool {
            var any_released = false;
            self.each(action, struct {
                fn visit(actions: Self, binding: Binding, came_up: *bool) void {
                    if (actions.cameUp(binding)) came_up.* = true;
                }
            }.visit, .{&any_released});
            switch (self.control(action).*) {
                .any_of => {},
                .directions => |*directions| if (self.isStickOut(directions, .before) and !self.isStickOut(directions, .now)) {
                    any_released = true;
                },
            }
            return any_released and !self.down(action);
        }

        /// A vector action as a direction, world-up +y, at most 1 long: opposite directions held
        /// together cancel, and a diagonal is as long as a straight line; or its stick, its dead zone
        /// removed, where that is longer. Zero for a button.
        pub fn vector(self: Self, action: Action) math.Vec2f {
            const directions = switch (self.control(action).*) {
                .any_of => return .{ .x = 0, .y = 0 },
                .directions => |*directions| directions,
            };
            const axis = struct {
                fn of(actions: Self, negative: *const Set, positive: *const Set) f32 {
                    return @as(f32, @floatFromInt(@intFromBool(actions.anyDown(positive)))) -
                        @as(f32, @floatFromInt(@intFromBool(actions.anyDown(negative))));
                }
            }.of;
            var raw: math.Vec2f = .{ .x = axis(self, &directions.left, &directions.right), .y = axis(self, &directions.down, &directions.up) };
            const length = @sqrt(raw.x * raw.x + raw.y * raw.y);
            if (length > 1) raw = .{ .x = raw.x / length, .y = raw.y / length };
            const stick = self.findStick(directions, .now);
            return if (stick.x * stick.x + stick.y * stick.y > raw.x * raw.x + raw.y * raw.y) stick else raw;
        }

        fn control(self: Self, action: Action) *const Control {
            return switch (action) {
                inline else => |tag| &@field(self.bindings, @tagName(tag)),
            };
        }

        fn anyDown(self: Self, bindings: *const Set) bool {
            for (bindings.constSlice()) |binding| if (self.isDown(binding)) return true;
            return false;
        }

        /// `visit(self, binding, extra...)` for every binding of `action`, a vector's directions all.
        fn each(self: Self, action: Action, comptime visit: anytype, extra: anytype) void {
            switch (self.control(action).*) {
                .any_of => |*bindings| for (bindings.constSlice()) |binding| @call(.auto, visit, .{ self, binding } ++ extra),
                .directions => |*directions| inline for (.{ "up", "down", "left", "right" }) |name| {
                    for (@field(directions, name).constSlice()) |binding| @call(.auto, visit, .{ self, binding } ++ extra);
                },
            }
        }

        /// The pads the actions read: every one connected, or the player's, held in `one`.
        fn pads(self: Self, one: *[1]Gamepad.Handle) []const Gamepad.Handle {
            return switch (self.devices) {
                .every => self.input.gamepads(),
                .player => |player| if (player.gamepad) |pad| {
                    one[0] = pad;
                    return one;
                } else &.{},
            };
        }

        fn readsKeyboardAndMouse(self: Self) bool {
            return switch (self.devices) {
                .every => true,
                .player => |player| player.keyboard_and_mouse,
            };
        }

        const When = enum { now, before };

        /// The stick of `directions` with its dead zone removed, now or as the step began — the one
        /// pushed furthest of the pads read; zero with no stick.
        fn findStick(self: Self, directions: *const Control.Directions, when: When) math.Vec2f {
            const stick = directions.stick orelse return .{ .x = 0, .y = 0 };
            const axes = stick.axes();
            var furthest: math.Vec2f = .{ .x = 0, .y = 0 };
            var one: [1]Gamepad.Handle = undefined;
            for (self.pads(&one)) |handle| {
                const pad = self.input.state.findPad(handle) orelse continue;
                const values = switch (when) {
                    .now => pad.axes,
                    .before => pad.axes_before,
                };
                const moved = Gamepad.removeDeadZone(.{ .x = values.get(axes.x), .y = values.get(axes.y) }, directions.dead_zone);
                if (moved.x * moved.x + moved.y * moved.y > furthest.x * furthest.x + furthest.y * furthest.y) furthest = moved;
            }
            return furthest;
        }

        fn isStickOut(self: Self, directions: *const Control.Directions, when: When) bool {
            const stick = self.findStick(directions, when);
            return stick.x != 0 or stick.y != 0;
        }

        fn isDown(self: Self, binding: Binding) bool {
            var one: [1]Gamepad.Handle = undefined;
            return switch (binding) {
                .keyboard => |key| self.readsKeyboardAndMouse() and self.input.isKeyDown(key),
                .mouse_button => |button| self.readsKeyboardAndMouse() and self.input.isMouseButtonDown(button),
                .gamepad_button => |button| for (self.pads(&one)) |pad| {
                    if (self.input.isGamepadButtonDown(pad, button)) break true;
                } else false,
            };
        }

        fn wentDown(self: Self, binding: Binding) bool {
            var one: [1]Gamepad.Handle = undefined;
            return switch (binding) {
                .keyboard => |key| self.readsKeyboardAndMouse() and self.input.wasKeyPressed(key),
                .mouse_button => |button| self.readsKeyboardAndMouse() and self.input.wasMouseButtonPressed(button),
                .gamepad_button => |button| for (self.pads(&one)) |pad| {
                    if (self.input.wasGamepadButtonPressed(pad, button)) break true;
                } else false,
            };
        }

        fn cameUp(self: Self, binding: Binding) bool {
            var one: [1]Gamepad.Handle = undefined;
            return switch (binding) {
                .keyboard => |key| self.readsKeyboardAndMouse() and self.input.wasKeyReleased(key),
                .mouse_button => |button| self.readsKeyboardAndMouse() and self.input.wasMouseButtonReleased(button),
                .gamepad_button => |button| for (self.pads(&one)) |pad| {
                    if (self.input.wasGamepadButtonReleased(pad, button)) break true;
                } else false,
            };
        }
    };
}

const InputState = @import("InputState.zig");
const WindowSystem = @import("../window_system/window_system.zig");

const TestAction = enum { move, attack, pause };
const TestActions = Actions(TestAction);
const test_bindings: TestActions.Bindings = .{
    .move = .vector(.{
        .up = &.{ .key(.w), .key(.up) },
        .down = &.{ .key(.s), .key(.down) },
        .left = &.{ .key(.a), .key(.left) },
        .right = &.{ .key(.d), .key(.right) },
    }),
    .attack = .button(&.{ .key(.space), .mouse(.left) }),
    .pause = .button(&.{.key(.escape)}),
};

const test_window: WindowSystem.WindowHandle = .{ .value = 1 };

fn keyEvent(which: Input.Key, action: Input.KeyAction) WindowSystem.Event {
    return .{ .key = .{ .window = test_window, .key = which, .action = action, .mods = .{} } };
}

fn mouseEvent(which: Input.MouseButton, action: Input.KeyAction) WindowSystem.Event {
    return .{ .mouse_button = .{ .window = test_window, .button = which, .action = action, .mods = .{} } };
}

test "a button is pressed, down and released through any of its bindings" {
    var state: InputState = .{};
    const actions: TestActions = .init(state.input(), &test_bindings, .every);

    state.beginFrame();
    state.apply(mouseEvent(.left, .press));
    try std.testing.expect(actions.pressed(.attack));
    try std.testing.expect(actions.down(.attack));
    try std.testing.expect(!actions.pressed(.pause));

    state.beginFrame();
    try std.testing.expect(!actions.pressed(.attack));
    try std.testing.expect(actions.down(.attack));

    state.beginFrame();
    state.apply(mouseEvent(.left, .release));
    try std.testing.expect(actions.released(.attack));
    try std.testing.expect(!actions.down(.attack));
}

test "a second binding pressed while the first is held does not start the action again, and it ends with the last" {
    var state: InputState = .{};
    const actions: TestActions = .init(state.input(), &test_bindings, .every);

    state.beginFrame();
    state.apply(keyEvent(.space, .press));
    state.beginFrame();
    state.apply(mouseEvent(.left, .press));
    try std.testing.expect(!actions.pressed(.attack));

    state.beginFrame();
    state.apply(keyEvent(.space, .release));
    try std.testing.expect(!actions.released(.attack));
    try std.testing.expect(actions.down(.attack));

    state.beginFrame();
    state.apply(mouseEvent(.left, .release));
    try std.testing.expect(actions.released(.attack));
}

test "a vector is its directions, opposites cancelling and a diagonal no longer than 1" {
    var state: InputState = .{};
    const actions: TestActions = .init(state.input(), &test_bindings, .every);

    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, actions.vector(.move));
    try std.testing.expect(!actions.down(.move));

    state.beginFrame();
    state.apply(keyEvent(.w, .press));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 1 }, actions.vector(.move));
    try std.testing.expect(actions.pressed(.move));

    state.beginFrame();
    state.apply(keyEvent(.right, .press));
    const diagonal = actions.vector(.move);
    try std.testing.expectApproxEqAbs(@as(f32, std.math.sqrt1_2), diagonal.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, std.math.sqrt1_2), diagonal.y, 1e-6);
    try std.testing.expect(!actions.pressed(.move));

    state.beginFrame();
    state.apply(keyEvent(.s, .press));
    try std.testing.expectEqual(math.Vec2f{ .x = 1, .y = 0 }, actions.vector(.move));

    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, actions.vector(.attack));
}

test "bindings are data: a player's own set, changed at run time, is what the actions read" {
    var state: InputState = .{};
    var mine = test_bindings;
    mine.pause.any_of = .{};
    try mine.pause.any_of.append(.key(.p));
    const actions: TestActions = .init(state.input(), &mine, .every);

    state.beginFrame();
    state.apply(keyEvent(.escape, .press));
    try std.testing.expect(!actions.pressed(.pause));
    state.apply(keyEvent(.p, .press));
    try std.testing.expect(actions.pressed(.pause));
}

const PadAction = enum { move, jump };
const PadActions = Actions(PadAction);
const pad_bindings: PadActions.Bindings = .{
    .move = .vector(.{ .up = &.{.key(.w)}, .right = &.{ .key(.d), .pad(.dpad_right) }, .stick = .left }),
    .jump = .button(&.{ .key(.space), .pad(.south) }),
};

fn connectPad(state: *InputState, pad: Gamepad.Handle) void {
    state.apply(.{ .gamepad_connected = .{ .gamepad = pad, .info = .{} } });
}

fn padButton(pad: Gamepad.Handle, button: Gamepad.Button, action: Input.KeyAction) WindowSystem.Event {
    return .{ .gamepad_button = .{ .gamepad = pad, .button = button, .action = action } };
}

fn moveStick(state: *InputState, pad: Gamepad.Handle, x: f32, y: f32) void {
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_x, .value = x } });
    state.apply(.{ .gamepad_axis = .{ .gamepad = pad, .axis = .left_y, .value = y } });
}

test "a gamepad's button is a binding like a key, read from any pad" {
    var state: InputState = .{};
    const actions: PadActions = .init(state.input(), &pad_bindings, .every);
    const first: Gamepad.Handle = .{ .value = 1 };
    const second: Gamepad.Handle = .{ .value = 2 };
    connectPad(&state, first);
    connectPad(&state, second);

    state.beginFrame();
    state.apply(padButton(second, .south, .press));
    try std.testing.expect(actions.pressed(.jump));
    try std.testing.expect(actions.down(.jump));

    state.beginFrame();
    state.apply(padButton(second, .south, .release));
    try std.testing.expect(actions.released(.jump));

    state.beginFrame();
    state.apply(padButton(first, .dpad_right, .press));
    try std.testing.expectEqual(math.Vec2f{ .x = 1, .y = 0 }, actions.vector(.move));
}

test "a stick moves a vector past its dead zone, the longer of it and the keys winning" {
    var state: InputState = .{};
    const actions: PadActions = .init(state.input(), &pad_bindings, .every);
    const pad: Gamepad.Handle = .{ .value = 1 };
    connectPad(&state, pad);

    // Inside the dead zone: nothing.
    moveStick(&state, pad, 0.1, 0.1);
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, actions.vector(.move));
    try std.testing.expect(!actions.down(.move));

    // Halfway across the zone's band to the left: half a vector, pointing left.
    const zone: Gamepad.DeadZone = .{};
    moveStick(&state, pad, -(zone.inner + zone.outer) / 2, 0);
    const half = actions.vector(.move);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), half.x, 1e-6);
    try std.testing.expect(actions.down(.move));

    // A key's whole length is longer than half a stick: the key wins.
    state.apply(keyEvent(.w, .press));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 1 }, actions.vector(.move));
}

test "a stick pushed out starts a vector and coming back ends it, each once" {
    var state: InputState = .{};
    const actions: PadActions = .init(state.input(), &pad_bindings, .every);
    const pad: Gamepad.Handle = .{ .value = 1 };
    connectPad(&state, pad);

    state.beginFrame();
    moveStick(&state, pad, 0, 1);
    try std.testing.expect(actions.pressed(.move));

    state.beginFrame();
    moveStick(&state, pad, 0.3, 0.9);
    try std.testing.expect(!actions.pressed(.move));
    try std.testing.expect(!actions.released(.move));

    state.beginFrame();
    moveStick(&state, pad, 0, 0);
    try std.testing.expect(actions.released(.move));
    try std.testing.expect(!actions.down(.move));

    // A key held while the stick comes back keeps the vector going.
    state.beginFrame();
    moveStick(&state, pad, 1, 0);
    state.apply(keyEvent(.d, .press));
    state.beginFrame();
    moveStick(&state, pad, 0, 0);
    try std.testing.expect(!actions.released(.move));
}

test "a player's view reads its pad, and the keyboard and mouse only when they are its" {
    var state: InputState = .{};
    const mine: Gamepad.Handle = .{ .value = 1 };
    const theirs: Gamepad.Handle = .{ .value = 2 };
    connectPad(&state, mine);
    connectPad(&state, theirs);
    const pad_only: PadActions = .init(state.input(), &pad_bindings, .{ .player = .{ .gamepad = mine, .keyboard_and_mouse = false } });
    const keyboard_only: PadActions = .init(state.input(), &pad_bindings, .{ .player = .{ .gamepad = null, .keyboard_and_mouse = true } });

    state.beginFrame();
    state.apply(padButton(theirs, .south, .press));
    moveStick(&state, theirs, 1, 0);
    try std.testing.expect(!pad_only.pressed(.jump));
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, pad_only.vector(.move));
    try std.testing.expect(!keyboard_only.pressed(.jump));

    state.apply(keyEvent(.space, .press));
    try std.testing.expect(!pad_only.pressed(.jump));
    try std.testing.expect(keyboard_only.pressed(.jump));

    state.apply(padButton(mine, .south, .press));
    try std.testing.expect(pad_only.pressed(.jump));
}
