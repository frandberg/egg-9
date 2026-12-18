//! A game's input as the actions it names, not the keys it reads: `move`, `attack`, `pause`, each
//! bound to keys and mouse buttons by data, so the code says what the player does and the bindings
//! say how — and can be changed, by a settings screen or a file, without touching the code.
//!
//! ```zig
//! const Action = enum { move, attack, pause };
//! const Controls = engine.Input.Actions(Action);
//! const defaults: Controls.Bindings = .{
//!     .move = .vector(.{ .up = &.{ .key(.w), .key(.up) }, .down = &.{ .key(.s), .key(.down) },
//!                        .left = &.{ .key(.a), .key(.left) }, .right = &.{ .key(.d), .key(.right) } }),
//!     .attack = .button(&.{ .key(.space), .mouse(.left) }),
//!     .pause = .button(&.{.key(.escape)}),
//! };
//!
//! // Each step, over that step's `Input`:
//! const controls: Controls = .init(input, &self.bindings);
//! if (controls.pressed(.attack)) ...
//! const walk = controls.vector(.move); // world-up is +y, never longer than 1
//! ```
//!
//! **Bindings are plain data, stored inline** (`utils.BoundedArray`), as authored data is: a copy is a
//! `memcpy`, nothing is owned, and a player's own set is a value the game keeps beside the defaults.
//! A binding is a key or a mouse button; a gamepad's buttons and sticks join the same union when the
//! input has them.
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

/// The actions of the enum `Action`: its `Bindings`, and the per-step view that answers for each.
pub fn Actions(comptime Action: type) type {
    if (@typeInfo(Action) != .@"enum") @compileError("an action set is an enum, not " ++ @typeName(Action));

    return struct {
        const Self = @This();

        /// One way to trigger an action: a key, by its position, or a mouse button.
        pub const Binding = union(enum) {
            keyboard: Input.Key,
            mouse_button: Input.MouseButton,

            pub fn key(which: Input.Key) Binding {
                return .{ .keyboard = which };
            }

            pub fn mouse(which: Input.MouseButton) Binding {
                return .{ .mouse_button = which };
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
            /// A vector: four directions, each a set of bindings — movement, aiming.
            directions: Directions,

            pub const Directions = struct {
                up: Set = .{},
                down: Set = .{},
                left: Set = .{},
                right: Set = .{},
            };

            /// A button triggered by any of `bindings`. Comptime, for a game's defaults; a set made at
            /// run time is built with `Set`'s own `append`.
            pub fn button(comptime bindings: []const Binding) Control {
                return .{ .any_of = set(bindings) };
            }

            /// A vector whose directions are each triggered by any of their bindings.
            pub fn vector(comptime directions: struct {
                up: []const Binding = &.{},
                down: []const Binding = &.{},
                left: []const Binding = &.{},
                right: []const Binding = &.{},
            }) Control {
                return .{ .directions = .{
                    .up = set(directions.up),
                    .down = set(directions.down),
                    .left = set(directions.left),
                    .right = set(directions.right),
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

        input: Input,
        bindings: *const Bindings,

        /// The actions as `input` has them this step, bound by `bindings`. Both are read, never kept
        /// past the step.
        pub fn init(input: Input, bindings: *const Bindings) Self {
            return .{ .input = input, .bindings = bindings };
        }

        /// Held right now: any binding of a button, or of any of a vector's directions.
        pub fn down(self: Self, action: Action) bool {
            return switch (self.control(action).*) {
                .any_of => |*bindings| self.anyDown(bindings),
                .directions => |*directions| self.anyDown(&directions.up) or self.anyDown(&directions.down) or
                    self.anyDown(&directions.left) or self.anyDown(&directions.right),
            };
        }

        /// Started this step: down now, and none of its bindings was held before this step. A second
        /// key pressed while the first is held does not start the action again.
        pub fn pressed(self: Self, action: Action) bool {
            var any_pressed = false;
            var held_before = false;
            self.each(action, struct {
                fn visit(input: Input, binding: Binding, pressed_now: *bool, held: *bool) void {
                    if (wentDown(input, binding)) pressed_now.* = true else if (isDown(input, binding)) held.* = true;
                }
            }.visit, .{ &any_pressed, &held_before });
            return any_pressed and !held_before;
        }

        /// Ended this step: one of its bindings came up and none is still held.
        pub fn released(self: Self, action: Action) bool {
            var any_released = false;
            self.each(action, struct {
                fn visit(input: Input, binding: Binding, came_up: *bool) void {
                    if (cameUp(input, binding)) came_up.* = true;
                }
            }.visit, .{&any_released});
            return any_released and !self.down(action);
        }

        /// A vector action as a direction, world-up +y, at most 1 long: opposite directions held
        /// together cancel, and a diagonal is as long as a straight line. Zero for a button.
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
            const raw: math.Vec2f = .{ .x = axis(self, &directions.left, &directions.right), .y = axis(self, &directions.down, &directions.up) };
            const length = @sqrt(raw.x * raw.x + raw.y * raw.y);
            if (length <= 1) return raw;
            return .{ .x = raw.x / length, .y = raw.y / length };
        }

        fn control(self: Self, action: Action) *const Control {
            return switch (action) {
                inline else => |tag| &@field(self.bindings, @tagName(tag)),
            };
        }

        fn anyDown(self: Self, bindings: *const Set) bool {
            for (bindings.constSlice()) |binding| if (isDown(self.input, binding)) return true;
            return false;
        }

        /// `visit(input, binding, extra...)` for every binding of `action`, a vector's directions all.
        fn each(self: Self, action: Action, comptime visit: anytype, extra: anytype) void {
            switch (self.control(action).*) {
                .any_of => |*bindings| for (bindings.constSlice()) |binding| @call(.auto, visit, .{ self.input, binding } ++ extra),
                .directions => |*directions| inline for (.{ "up", "down", "left", "right" }) |name| {
                    for (@field(directions, name).constSlice()) |binding| @call(.auto, visit, .{ self.input, binding } ++ extra);
                },
            }
        }

        fn isDown(input: Input, binding: Binding) bool {
            return switch (binding) {
                .keyboard => |key| input.isKeyDown(key),
                .mouse_button => |button| input.isMouseButtonDown(button),
            };
        }

        fn wentDown(input: Input, binding: Binding) bool {
            return switch (binding) {
                .keyboard => |key| input.wasKeyPressed(key),
                .mouse_button => |button| input.wasMouseButtonPressed(button),
            };
        }

        fn cameUp(input: Input, binding: Binding) bool {
            return switch (binding) {
                .keyboard => |key| input.wasKeyReleased(key),
                .mouse_button => |button| input.wasMouseButtonReleased(button),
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
    const actions: TestActions = .init(state.input(), &test_bindings);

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
    const actions: TestActions = .init(state.input(), &test_bindings);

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
    const actions: TestActions = .init(state.input(), &test_bindings);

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
    const actions: TestActions = .init(state.input(), &mine);

    state.beginFrame();
    state.apply(keyEvent(.escape, .press));
    try std.testing.expect(!actions.pressed(.pause));
    state.apply(keyEvent(.p, .press));
    try std.testing.expect(actions.pressed(.pause));
}
