//! An animator playing: a `SpriteAnimation`'s states found in an atlas, the state it is in, its
//! parameters' values and its clock. Live state, kept with the sprite it animates (`AnimatorSet`):
//! `set` is how an app says what is going on — a struct of its own, a field per parameter —
//! `advance` takes the first transition that applies and moves the clock on, and `findFrame` is the
//! frame to draw.

const std = @import("std");
const core = @import("core");
const utils = @import("utils");
const SpriteAnimation = @import("SpriteAnimation.zig");
const Playback = @import("Playback.zig");

const Atlas = core.Assets.Atlas;
const log = std.log.scoped(.engine);

const Animator = @This();

/// A state found in the atlas: its animation's index there, or `null` for a name the atlas lacks.
const State = struct {
    animation: ?u32,
    speed: f32,
};

/// A transition with its states and parameters as indices.
const Transition = struct {
    from: ?u8,
    to: u8,
    when: utils.BoundedArray(Condition, SpriteAnimation.max_conditions) = .{},
    after_finish: bool,
};

const Condition = struct {
    parameter: u8,
    is: SpriteAnimation.Check,
};

states: utils.BoundedArray(State, SpriteAnimation.max_states) = .{},
transitions: utils.BoundedArray(Transition, SpriteAnimation.max_transitions) = .{},
/// The parameters by name, with their values now.
parameters: utils.BoundedArray(SpriteAnimation.Parameter, SpriteAnimation.max_parameters),
/// The state it is in, an index in `states`.
state: u8 = 0,
playback: Playback,

/// The animator `component` describes, its names found in `atlas` and started in its first state.
/// `error.UnknownAtlasAnimation` for a first state the atlas lacks, or no state at all, logged with the
/// name. Any other state the atlas lacks, and a transition naming a state or parameter there is not,
/// is logged and left out: the animator plays what it can.
pub fn init(atlas: Atlas, component: SpriteAnimation) error{UnknownAtlasAnimation}!Animator {
    var self: Animator = .{ .parameters = component.parameters, .playback = undefined };
    for (component.states.constSlice()) |state| {
        const animation = atlas.findAnimation(state.name.text());
        if (animation == null and self.states.len > 0) log.warn("atlas has no animation named '{s}'; the animator never plays it", .{state.name.text()});
        self.states.append(.{ .animation = animation, .speed = state.speed }) catch unreachable;
    }
    if (self.states.len == 0 or self.states.constSlice()[0].animation == null) {
        log.err("atlas has no animation named '{s}' to start in", .{if (component.states.len > 0) component.states.constSlice()[0].name.text() else ""});
        return error.UnknownAtlasAnimation;
    }
    for (component.transitions.constSlice()) |transition| {
        if (self.resolve(component, transition)) |resolved| {
            self.transitions.append(resolved) catch unreachable;
        } else |err| log.warn("animator transition to '{s}' left out: {t}", .{ transition.to.text(), err });
    }
    self.playback = .{ .animation = self.states.constSlice()[0].animation.?, .speed = self.states.constSlice()[0].speed, .playing = component.playing };
    return self;
}

fn resolve(self: *const Animator, component: SpriteAnimation, transition: SpriteAnimation.Transition) !Transition {
    var resolved: Transition = .{
        .from = if (transition.from) |from| try findState(component, self, from.text()) else null,
        .to = try findState(component, self, transition.to.text()),
        .after_finish = transition.after_finish,
    };
    for (transition.when.constSlice()) |condition| {
        const parameter = self.findParameter(condition.parameter.text()) orelse return error.UnknownAnimationParameter;
        resolved.when.append(.{ .parameter = parameter, .is = condition.is }) catch unreachable;
    }
    return resolved;
}

fn findState(component: SpriteAnimation, self: *const Animator, name: []const u8) !u8 {
    for (component.states.constSlice(), self.states.constSlice(), 0..) |state, found, index| {
        if (std.mem.eql(u8, state.name.text(), name)) return if (found.animation != null) @intCast(index) else error.UnknownAtlasAnimation;
    }
    return error.UnknownAnimationState;
}

fn findParameter(self: *const Animator, name: []const u8) ?u8 {
    for (self.parameters.constSlice(), 0..) |parameter, index| {
        if (std.mem.eql(u8, parameter.name.text(), name)) return @intCast(index);
    }
    return null;
}

/// Each field of `parameters`, a struct of the app's — `.{ .grounded = on_floor, .speed = speed }` —
/// set as the parameter of its name, tested by the next `advance`: a `bool` field a bool parameter, a
/// float one (`f32`, or a literal) a float parameter. It may name some of the parameters only; the
/// rest keep their values. Every field is checked before any is set, so a refused set changes
/// nothing: `error.UnknownAnimationParameter` for a field the animator has no parameter of,
/// `error.AnimationParameterKind` for a float field naming a bool parameter, or the reverse.
pub fn set(self: *Animator, parameters: anytype) !void {
    const Parameters = @TypeOf(parameters);
    if (@typeInfo(Parameters) != .@"struct") @compileError("an animator's parameters are set from a struct, a field per parameter; got " ++ @typeName(Parameters));
    const names = @typeInfo(Parameters).@"struct".field_names;
    var indices: [names.len]u8 = undefined;
    inline for (names, &indices) |name, *index| {
        const value = toValue(name, @field(parameters, name));
        index.* = self.findParameter(name) orelse return error.UnknownAnimationParameter;
        if (std.meta.activeTag(self.parameters.constSlice()[index.*].value) != std.meta.activeTag(value)) return error.AnimationParameterKind;
    }
    inline for (names, indices) |name, index| {
        self.parameters.slice()[index].value = toValue(name, @field(parameters, name));
    }
}

/// A field of the parameters `set` is handed, as the value of its kind.
fn toValue(comptime name: []const u8, value: anytype) SpriteAnimation.Value {
    return switch (@TypeOf(value)) {
        bool => .{ .bool = value },
        f32, comptime_float, comptime_int => .{ .float = value },
        else => @compileError("animator parameter '" ++ name ++ "' is a " ++ @typeName(@TypeOf(value)) ++ "; a parameter is a bool or an f32"),
    };
}

/// One step of `dt` seconds: the first transition from this state or any, to another, whose
/// conditions all hold — and, `after_finish`, whose state's animation has finished — is taken, the new
/// state's animation starting from its beginning; then the clock moves on.
pub fn advance(self: *Animator, atlas: Atlas, dt: f32) void {
    const finished = if (self.playback.findFrame(atlas)) |frame| frame.finished else false;
    for (self.transitions.constSlice()) |transition| {
        if (transition.from) |from| if (from != self.state) continue;
        if (transition.to == self.state) continue;
        if (transition.after_finish and !finished) continue;
        if (!self.holds(transition)) continue;
        self.enter(transition.to);
        break;
    }
    self.playback.advance(dt);
}

fn holds(self: *const Animator, transition: Transition) bool {
    for (transition.when.constSlice()) |condition| {
        const value = self.parameters.constSlice()[condition.parameter].value;
        const holding = switch (condition.is) {
            .set => value == .bool and value.bool,
            .unset => value == .bool and !value.bool,
            .above => |limit| value == .float and value.float > limit,
            .below => |limit| value == .float and value.float < limit,
        };
        if (!holding) return false;
    }
    return true;
}

fn enter(self: *Animator, state: u8) void {
    const entered = self.states.constSlice()[state];
    self.state = state;
    self.playback = .{ .animation = entered.animation.?, .speed = entered.speed, .playing = self.playback.playing };
}

/// The frame showing now, or `null` when the atlas no longer has the animation.
pub fn findFrame(self: Animator, atlas: Atlas) ?Atlas.Animation.Frame {
    return self.playback.findFrame(atlas);
}

const testing = struct {
    /// Five one-frame-ish tags: idle, run (two frames), jump, land (once, 0.1 s), and a lone frame.
    const layout: @import("asset").AtlasLayout = .{
        .frames = &.{
            .{ .filename = "idle", .frame = .{ .x = 0, .y = 0, .w = 8, .h = 8 } },
            .{ .filename = "run_1", .frame = .{ .x = 8, .y = 0, .w = 8, .h = 8 } },
            .{ .filename = "run_2", .frame = .{ .x = 16, .y = 0, .w = 8, .h = 8 } },
            .{ .filename = "jump", .frame = .{ .x = 24, .y = 0, .w = 8, .h = 8 } },
            .{ .filename = "land", .frame = .{ .x = 32, .y = 0, .w = 8, .h = 8 } },
        },
        .meta = .{ .image = "p.png", .size = .{ .w = 40, .h = 8 }, .frameTags = &.{
            .{ .name = "idle", .from = 0, .to = 0 },
            .{ .name = "run", .from = 1, .to = 2 },
            .{ .name = "jump", .from = 3, .to = 3 },
            .{ .name = "land", .from = 4, .to = 4, .repeat = "1" },
        } },
    };

    fn atlas() Atlas {
        return .{ .page = .next(), .layout = &layout, .pixels_per_unit = 8, .filter = .nearest };
    }

    fn name(text: []const u8) SpriteAnimation.Name {
        return SpriteAnimation.Name.fromText(text) catch unreachable;
    }

    fn character() SpriteAnimation {
        var component: SpriteAnimation = .{};
        for ([_][]const u8{ "idle", "run", "jump", "land" }) |state| component.states.append(.{ .name = name(state) }) catch unreachable;
        component.parameters.append(.{ .name = name("grounded"), .value = .{ .bool = true } }) catch unreachable;
        component.parameters.append(.{ .name = name("speed"), .value = .{ .float = 0 } }) catch unreachable;
        var jump: SpriteAnimation.Transition = .{ .to = name("jump") };
        jump.when.append(.{ .parameter = name("grounded"), .is = .unset }) catch unreachable;
        var land: SpriteAnimation.Transition = .{ .from = name("jump"), .to = name("land") };
        land.when.append(.{ .parameter = name("grounded"), .is = .set }) catch unreachable;
        const back: SpriteAnimation.Transition = .{ .from = name("land"), .to = name("idle"), .after_finish = true };
        var run: SpriteAnimation.Transition = .{ .from = name("idle"), .to = name("run") };
        run.when.append(.{ .parameter = name("speed"), .is = .{ .above = 0.5 } }) catch unreachable;
        var stop: SpriteAnimation.Transition = .{ .from = name("run"), .to = name("idle") };
        stop.when.append(.{ .parameter = name("speed"), .is = .{ .below = 0.5 } }) catch unreachable;
        for ([_]SpriteAnimation.Transition{ jump, land, back, run, stop }) |transition| component.transitions.append(transition) catch unreachable;
        return component;
    }
};

test "an animator starts in its first state and follows the first transition that applies" {
    const atlas = testing.atlas();
    var animator = try Animator.init(atlas, testing.character());
    try std.testing.expectEqual(@as(u32, 0), animator.findFrame(atlas).?.index);

    try animator.set(.{ .speed = 2 });
    animator.advance(atlas, 0.05);
    // idle → run, its clock restarted and then moved on.
    try std.testing.expectEqual(@as(u8, 1), animator.state);
    try std.testing.expectEqual(@as(f32, 0.05), animator.playback.elapsed);

    // Unset grounded: "to jump from any state" is first in the list, so it beats run → idle too.
    try animator.set(.{ .speed = 0, .grounded = false });
    animator.advance(atlas, 0.01);
    try std.testing.expectEqual(@as(u8, 2), animator.state);
    // A transition to the state it is in is never taken: jump stays jump, its clock running on.
    animator.advance(atlas, 0.01);
    try std.testing.expectEqual(@as(u8, 2), animator.state);
    try std.testing.expectApproxEqAbs(@as(f32, 0.02), animator.playback.elapsed, 1e-6);
}

test "a transition after finishing waits for a once-only animation's end" {
    const atlas = testing.atlas();
    var animator = try Animator.init(atlas, testing.character());
    try animator.set(.{ .grounded = false });
    animator.advance(atlas, 0.01);
    try animator.set(.{ .grounded = true });
    animator.advance(atlas, 0.01);
    try std.testing.expectEqual(@as(u8, 3), animator.state);
    // `land` plays once, 0.1 s: not finished at 0.06 s, so land → idle waits.
    animator.advance(atlas, 0.05);
    animator.advance(atlas, 0.01);
    try std.testing.expectEqual(@as(u8, 3), animator.state);
    animator.advance(atlas, 0.05);
    animator.advance(atlas, 0.01);
    try std.testing.expectEqual(@as(u8, 0), animator.state);
}

test "parameters are set by their fields' names and kinds, and a wrong one refused" {
    var animator = try Animator.init(testing.atlas(), testing.character());
    try std.testing.expectError(error.UnknownAnimationParameter, animator.set(.{ .health = 1 }));
    try std.testing.expectError(error.AnimationParameterKind, animator.set(.{ .grounded = 1 }));
    try std.testing.expectError(error.AnimationParameterKind, animator.set(.{ .speed = true }));
    try std.testing.expectEqual(SpriteAnimation.Value{ .bool = true }, animator.parameters.constSlice()[0].value);
    // A runtime f32 is a float, as a literal is.
    const speed: f32 = 3;
    try animator.set(.{ .speed = speed });
    try std.testing.expectEqual(SpriteAnimation.Value{ .float = 3 }, animator.parameters.constSlice()[1].value);
}

test "a set with one wrong field sets none of them" {
    var animator = try Animator.init(testing.atlas(), testing.character());
    // `grounded` is good and comes first; `health` is no parameter, so `grounded` must stay true.
    try std.testing.expectError(error.UnknownAnimationParameter, animator.set(.{ .grounded = false, .health = 1 }));
    try std.testing.expectError(error.AnimationParameterKind, animator.set(.{ .grounded = false, .speed = true }));
    try std.testing.expectEqual(SpriteAnimation.Value{ .bool = true }, animator.parameters.constSlice()[0].value);
}

test "a transition naming a parameter or state the animator lacks is left out, the rest kept" {
    var component = testing.character();
    var broken: SpriteAnimation.Transition = .{ .to = testing.name("idle") };
    broken.when.append(.{ .parameter = testing.name("health"), .is = .set }) catch unreachable;
    component.transitions.slice()[0] = broken;
    const animator = try Animator.init(testing.atlas(), component);
    try std.testing.expectEqual(@as(usize, 4), animator.transitions.len);
    // Started where the component says, whatever is left out.
    try std.testing.expectEqual(@as(u8, 0), animator.state);
}
