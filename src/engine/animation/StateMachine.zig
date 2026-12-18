//! An animator running for one sprite: its states' clips resolved in the sprite's atlas once — a clip
//! per direction for a directional state — the state it is in and the direction it plays, its
//! parameters' values and its clock. `advance` takes the first transition that applies — spending the
//! triggers it read — turns a directional state to the direction nearest the facing parameter, and
//! moves the clock on; `findFrame` is the frame to show, and whether it is mirrored.
//! Kept by an `AnimatorSet`, one per animated sprite; owns its clips, and its states, transitions and
//! values, allocated to what its animator uses: an animated sprite costs what its animator has, not
//! what one may hold (`Animator.max_states`, …).

const std = @import("std");
const core = @import("core");
const utils = @import("utils");
const Animator = @import("Animator.zig");
const Clip = @import("Clip.zig");

const Atlas = core.Assets.Atlas;
const log = std.log.scoped(.engine);

const StateMachine = @This();

const State = struct {
    /// One per direction, or one for a state that plays the same whichever way it faces.
    directions: []Direction,
    speed: f32,

    /// Whether any of its directions can play: a state with none is never entered.
    fn isPlayable(self: State) bool {
        for (self.directions) |direction| if (direction.clip != null) return true;
        return false;
    }
};

const Direction = struct {
    /// `null` for a frame tag the atlas lacks: never played.
    clip: ?Clip,
    angle: f32,
    mirrored: bool,
};

/// A transition with its states and parameters as indices.
const Transition = struct {
    from: ?u8,
    to: u8,
    when: utils.BoundedArray(Condition, Animator.max_conditions) = .{},
    after_finish: bool,
};

const Condition = struct {
    parameter: u8,
    is: Animator.Check,
};

/// A parameter's value now: a bool, a float, or whether a trigger is set and not yet spent.
pub const Value = union(enum) {
    bool: bool,
    float: f32,
    trigger: bool,
};

/// The frame showing: its index in the atlas, whether its animation has finished, and whether it is
/// drawn mirrored left to right.
pub const Frame = struct {
    index: u32,
    finished: bool,
    mirrored: bool,
};

states: []State = &.{},
/// The animator's transitions in its order, those naming what is not there left out.
transitions: []Transition = &.{},
values: []Value = &.{},
/// The float parameter directional states turn by, or `null` for none.
facing: ?u8 = null,
/// The state it is in, an index in `states`.
state: u8 = 0,
/// The direction of that state playing, an index in its `directions`.
direction: u8 = 0,
/// Seconds into the state's clip, at its speed.
elapsed: f32 = 0,
playing: bool,

/// What `init` fails with: out of memory resolving a clip, and a first state the atlas lacks.
pub const InitError = std.mem.Allocator.Error || error{AtlasAnimationUnknown};

/// What setting a parameter refuses: an index past the last, or a parameter of another kind.
pub const ParameterError = error{ AnimationParameterUnknown, AnimationParameterKindMismatch };

/// `animator` running on `atlas`, in its first state facing as its parameters start, every clip
/// resolved in `allocator`. `error.AtlasAnimationUnknown` for a first state the atlas has no frame
/// tag of, or no state at all, logged with the name. A frame tag of any other the atlas lacks, a
/// transition naming a state or parameter there is not, and a `facing` that is no float parameter, are
/// logged and left out: the animator plays what it can.
pub fn init(allocator: std.mem.Allocator, atlas: Atlas, animator: *const Animator, playing: bool) InitError!StateMachine {
    var self: StateMachine = .{ .playing = playing };
    errdefer self.deinit(allocator);
    self.states = try allocator.alloc(State, animator.states.len);
    // Each empty until it is resolved, so a failure part way frees what was.
    for (self.states) |*state| state.* = .{ .directions = &.{}, .speed = 1 };
    for (animator.states.constSlice(), self.states) |state, *resolved| {
        resolved.speed = state.speed;
        resolved.directions = try allocator.alloc(Direction, @max(state.directions.len, 1));
        for (resolved.directions) |*direction| direction.* = .{ .clip = null, .angle = 0, .mirrored = false };
        if (state.directions.len == 0) {
            resolved.directions[0].clip = try resolveClip(allocator, atlas, state.name.text());
        } else for (state.directions.constSlice(), resolved.directions) |direction, *into| {
            into.* = .{ .clip = try resolveClip(allocator, atlas, direction.animation.text()), .angle = direction.angle, .mirrored = direction.mirrored };
        }
    }
    if (self.states.len == 0 or !self.states[0].isPlayable()) {
        log.warn("atlas has no animation for '{s}' to start in", .{if (animator.states.len > 0) animator.states.constSlice()[0].name.text() else ""});
        return error.AtlasAnimationUnknown;
    }
    self.values = try allocator.alloc(Value, animator.parameters.len);
    for (animator.parameters.constSlice(), self.values) |parameter, *value| value.* = switch (parameter.value) {
        .bool => |set| .{ .bool = set },
        .float => |set| .{ .float = set },
        .trigger => .{ .trigger = false },
    };
    if (animator.facing.text().len > 0) {
        self.facing = findParameter(animator, animator.facing.text());
        if (self.facing) |index| if (self.values[index] != .float) {
            self.facing = null;
        };
        if (self.facing == null) log.warn("animator faces by '{s}', which is no float parameter; its directional states face right", .{animator.facing.text()});
    }
    var transitions: std.ArrayList(Transition) = try .initCapacity(allocator, animator.transitions.len);
    errdefer transitions.deinit(allocator);
    for (animator.transitions.constSlice()) |transition| {
        if (resolve(animator, &self, transition)) |resolved| {
            transitions.appendAssumeCapacity(resolved);
        } else |err| log.warn("animator transition to '{s}' left out: {t}", .{ transition.to.text(), err });
    }
    self.transitions = try transitions.toOwnedSlice(allocator);
    self.direction = self.findDirection(0);
    return self;
}

/// The clip of the frame tag `tag`, or `null` for one the atlas lacks, logged.
fn resolveClip(allocator: std.mem.Allocator, atlas: Atlas, tag: []const u8) std.mem.Allocator.Error!?Clip {
    const index = atlas.findAnimation(tag) orelse {
        log.warn("atlas has no animation named '{s}'; the animator never plays it", .{tag});
        return null;
    };
    return try Clip.fromAnimation(allocator, atlas.animation(index) orelse return null);
}

pub fn deinit(self: *StateMachine, allocator: std.mem.Allocator) void {
    for (self.states) |state| {
        for (state.directions) |direction| if (direction.clip) |clip| clip.deinit(allocator);
        allocator.free(state.directions);
    }
    allocator.free(self.states);
    allocator.free(self.transitions);
    allocator.free(self.values);
    self.* = .{ .playing = self.playing };
}

fn resolve(animator: *const Animator, self: *const StateMachine, transition: Animator.Transition) !Transition {
    var resolved: Transition = .{
        .from = if (transition.from) |from| try findState(animator, self, from.text()) else null,
        .to = try findState(animator, self, transition.to.text()),
        .after_finish = transition.after_finish,
    };
    for (transition.when.constSlice()) |condition| {
        const parameter = findParameter(animator, condition.parameter.text()) orelse return error.AnimationParameterUnknown;
        resolved.when.append(.{ .parameter = parameter, .is = condition.is }) catch unreachable;
    }
    return resolved;
}

fn findState(animator: *const Animator, self: *const StateMachine, name: []const u8) !u8 {
    for (animator.states.constSlice(), self.states, 0..) |state, found, index| {
        if (std.mem.eql(u8, state.name.text(), name)) return if (found.isPlayable()) @intCast(index) else error.AtlasAnimationUnknown;
    }
    return error.UnknownAnimationState;
}

fn findParameter(animator: *const Animator, name: []const u8) ?u8 {
    for (animator.parameters.constSlice(), 0..) |parameter, index| {
        if (std.mem.eql(u8, parameter.name.text(), name)) return @intCast(index);
    }
    return null;
}

/// The direction of state `state` nearest the facing parameter's angle, among those that play — 0 for
/// no facing parameter.
fn findDirection(self: *const StateMachine, state: u8) u8 {
    const angle = if (self.facing) |index| self.values[index].float else 0;
    var nearest: u8 = 0;
    var least = std.math.inf(f32);
    for (self.states[state].directions, 0..) |direction, index| {
        if (direction.clip == null) continue;
        const apart = Animator.measureApart(direction.angle, angle);
        if (apart < least) {
            least = apart;
            nearest = @intCast(index);
        }
    }
    return nearest;
}

/// Bool parameter `index` set to `value`, read by the next `advance`. `error.AnimationParameterUnknown`
/// for an index the animator has no parameter at, `error.AnimationParameterKindMismatch` for one of another
/// kind.
pub fn setBool(self: *StateMachine, index: u8, value: bool) ParameterError!void {
    const held = try self.findValue(index);
    if (held.* != .bool) return error.AnimationParameterKindMismatch;
    held.* = .{ .bool = value };
}

/// Float parameter `index` set to `value`, as `setBool` sets a bool.
pub fn setFloat(self: *StateMachine, index: u8, value: f32) ParameterError!void {
    const held = try self.findValue(index);
    if (held.* != .float) return error.AnimationParameterKindMismatch;
    held.* = .{ .float = value };
}

/// Trigger `index` set, until a transition that reads it is taken. Errors as `setBool`'s.
pub fn fire(self: *StateMachine, index: u8) ParameterError!void {
    const held = try self.findValue(index);
    if (held.* != .trigger) return error.AnimationParameterKindMismatch;
    held.* = .{ .trigger = true };
}

fn findValue(self: *StateMachine, index: u8) !*Value {
    if (index >= self.values.len) return error.AnimationParameterUnknown;
    return &self.values[index];
}

/// One step of `dt` seconds: the first transition from this state or any, to another, whose
/// conditions all hold — and, `after_finish`, whose state's clip has finished — is taken, the triggers
/// it read spent, and the new state's clip starts from its beginning; then a directional state turns to
/// the direction nearest the facing angle, its clock carrying on, and the clock moves on.
pub fn advance(self: *StateMachine, dt: f32) void {
    const finished = if (self.findFrame()) |frame| frame.finished else false;
    for (self.transitions) |transition| {
        if (transition.from) |from| if (from != self.state) continue;
        if (transition.to == self.state) continue;
        if (transition.after_finish and !finished) continue;
        if (!self.holds(transition)) continue;
        for (transition.when.constSlice()) |condition| if (condition.is == .fired) {
            self.values[condition.parameter] = .{ .trigger = false };
        };
        self.state = transition.to;
        self.elapsed = 0;
        break;
    }
    self.direction = self.findDirection(self.state);
    if (self.playing) self.elapsed += dt * self.states[self.state].speed;
}

fn holds(self: *const StateMachine, transition: Transition) bool {
    for (transition.when.constSlice()) |condition| {
        const value = self.values[condition.parameter];
        const holding = switch (condition.is) {
            .set => value == .bool and value.bool,
            .unset => value == .bool and !value.bool,
            .above => |limit| value == .float and value.float > limit,
            .below => |limit| value == .float and value.float < limit,
            .fired => value == .trigger and value.trigger,
        };
        if (!holding) return false;
    }
    return true;
}

/// The frame showing now.
pub fn findFrame(self: StateMachine) ?Frame {
    const direction = self.states[self.state].directions[self.direction];
    const frame = (direction.clip orelse return null).findFrame(self.elapsed);
    return .{ .index = frame.index, .finished = frame.finished, .mirrored = direction.mirrored };
}

const testing = struct {
    /// idle, run (two frames), jump, and land (once, 0.1 s).
    const layout: @import("asset").AtlasLayout = .{
        .frames = &.{
            .{ .filename = "idle", .frame = .{ .x = 0, .y = 0, .w = 1, .h = 1 } },
            .{ .filename = "run_1", .frame = .{ .x = 1, .y = 0, .w = 1, .h = 1 } },
            .{ .filename = "run_2", .frame = .{ .x = 2, .y = 0, .w = 1, .h = 1 } },
            .{ .filename = "jump", .frame = .{ .x = 3, .y = 0, .w = 1, .h = 1 } },
            .{ .filename = "land", .frame = .{ .x = 4, .y = 0, .w = 1, .h = 1 } },
        },
        .meta = .{ .image = "p.png", .size = .{ .w = 8, .h = 1 }, .frameTags = &.{
            .{ .name = "idle", .from = 0, .to = 0 },
            .{ .name = "run", .from = 1, .to = 2 },
            .{ .name = "jump", .from = 3, .to = 3 },
            .{ .name = "land", .from = 4, .to = 4, .repeat = "1" },
        } },
    };

    fn atlas() Atlas {
        return .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };
    }

    fn name(text: []const u8) Animator.Name {
        return Animator.Name.fromText(text) catch unreachable;
    }

    /// idle → run on `speed` above 0.5, any → jump on `grounded` unset, jump → land on `grounded`
    /// set, land → idle after it finishes, and any → jump on the trigger `bounce`.
    fn character() Animator {
        var animator: Animator = .{};
        for ([_][]const u8{ "idle", "run", "jump", "land" }) |state| animator.states.append(.{ .name = name(state) }) catch unreachable;
        animator.parameters.append(.{ .name = name("grounded"), .value = .{ .bool = true } }) catch unreachable;
        animator.parameters.append(.{ .name = name("speed"), .value = .{ .float = 0 } }) catch unreachable;
        animator.parameters.append(.{ .name = name("bounce"), .value = .trigger }) catch unreachable;
        var bounce: Animator.Transition = .{ .to = name("jump") };
        bounce.when.append(.{ .parameter = name("bounce"), .is = .fired }) catch unreachable;
        animator.transitions.append(bounce) catch unreachable;
        var run: Animator.Transition = .{ .from = name("idle"), .to = name("run") };
        run.when.append(.{ .parameter = name("speed"), .is = .{ .above = 0.5 } }) catch unreachable;
        animator.transitions.append(run) catch unreachable;
        var jump: Animator.Transition = .{ .to = name("jump") };
        jump.when.append(.{ .parameter = name("grounded"), .is = .unset }) catch unreachable;
        animator.transitions.append(jump) catch unreachable;
        var land: Animator.Transition = .{ .from = name("jump"), .to = name("land") };
        land.when.append(.{ .parameter = name("grounded"), .is = .set }) catch unreachable;
        animator.transitions.append(land) catch unreachable;
        animator.transitions.append(.{ .from = name("land"), .to = name("idle"), .after_finish = true }) catch unreachable;
        return animator;
    }
};

test "a state machine starts in its first state and follows the first transition that applies" {
    const animator = testing.character();
    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 0), machine.findFrame().?.index);
    try machine.setFloat(1, 2);
    machine.advance(0.05);
    try std.testing.expectEqual(@as(u8, 1), machine.state);
    try machine.setBool(0, false);
    machine.advance(0.05);
    try std.testing.expectEqual(@as(u8, 2), machine.state);
}

test "a transition after finishing waits for a once-only clip's end" {
    const animator = testing.character();
    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    try machine.setBool(0, false);
    machine.advance(0); // to jump
    try machine.setBool(0, true);
    machine.advance(0.05); // to land, 0.05 s in
    try std.testing.expectEqual(@as(u8, 3), machine.state);
    machine.advance(0.03); // land is 0.1 s long: not finished
    try std.testing.expectEqual(@as(u8, 3), machine.state);
    machine.advance(0.1);
    machine.advance(0); // finished: to idle
    try std.testing.expectEqual(@as(u8, 0), machine.state);
}

test "a parameter of the wrong kind, or past the last, is refused and changes nothing" {
    const animator = testing.character();
    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    try std.testing.expectError(error.AnimationParameterKindMismatch, machine.setFloat(0, 1));
    try std.testing.expectError(error.AnimationParameterKindMismatch, machine.setBool(1, true));
    try std.testing.expectError(error.AnimationParameterKindMismatch, machine.fire(0));
    try std.testing.expectError(error.AnimationParameterUnknown, machine.setBool(9, true));
    try std.testing.expectEqual(Value{ .bool = true }, machine.values[0]);
}

test "a trigger is taken once: the transition that reads it spends it" {
    const animator = testing.character();
    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    try machine.fire(2);
    machine.advance(0);
    try std.testing.expectEqual(@as(u8, 2), machine.state);
    try std.testing.expectEqual(Value{ .trigger = false }, machine.values[2]);
    // Back to idle by hand; nothing fires again.
    machine.state = 0;
    machine.advance(0);
    try std.testing.expectEqual(@as(u8, 0), machine.state);
}

test "a transition to a state the atlas lacks is left out, the rest kept" {
    var later = testing.character();
    later.states.slice()[1].name = testing.name("missing");
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var machine = try init(std.testing.allocator, testing.atlas(), &later, true);
    defer machine.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 4), machine.transitions.len);
}

test "a first state the atlas lacks fails the machine by name" {
    var first = testing.character();
    first.states.slice()[0].name = testing.name("missing");
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectError(error.AtlasAnimationUnknown, init(std.testing.allocator, testing.atlas(), &first, true));
}

test "an animator past eight states runs: a float picks one of 24, as a facing picks a direction's" {
    const count = 24;
    const layout: @import("asset").AtlasLayout = comptime blk: {
        @setEvalBranchQuota(20_000);
        var frames: [count]@import("asset").AtlasLayout.Frame = undefined;
        var tags: [count]@import("asset").AtlasLayout.FrameTag = undefined;
        for (0..count) |index| {
            frames[index] = .{ .filename = std.fmt.comptimePrint("f{d}", .{index}), .frame = .{ .x = index, .y = 0, .w = 1, .h = 1 } };
            tags[index] = .{ .name = std.fmt.comptimePrint("s{d}", .{index}), .from = index, .to = index };
        }
        const frozen_frames = frames;
        const frozen_tags = tags;
        break :blk .{ .frames = &frozen_frames, .meta = .{ .image = "p.png", .size = .{ .w = count, .h = 1 }, .frameTags = &frozen_tags } };
    };
    const atlas: Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };

    var animator: Animator = .{};
    animator.parameters.append(.{ .name = testing.name("facing"), .value = .{ .float = 0 } }) catch unreachable;
    for (0..count) |index| {
        var buffer: [8]u8 = undefined;
        const state = testing.name(std.fmt.bufPrint(&buffer, "s{d}", .{index}) catch unreachable);
        animator.states.append(.{ .name = state }) catch unreachable;
        var to: Animator.Transition = .{ .to = state };
        const at: f32 = @floatFromInt(index);
        to.when.append(.{ .parameter = testing.name("facing"), .is = .{ .above = at - 0.5 } }) catch unreachable;
        to.when.append(.{ .parameter = testing.name("facing"), .is = .{ .below = at + 0.5 } }) catch unreachable;
        animator.transitions.append(to) catch unreachable;
    }

    var machine = try init(std.testing.allocator, atlas, &animator, true);
    defer machine.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, count), machine.transitions.len);
    try machine.setFloat(0, 17);
    machine.advance(0.01);
    try std.testing.expectEqual(@as(u8, 17), machine.state);
    try std.testing.expectEqual(@as(u32, 17), machine.findFrame().?.index);
}

test "a machine that runs out of memory part way frees what it had" {
    const animator = testing.character();
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn make(allocator: std.mem.Allocator, layout_atlas: Atlas, made_from: *const Animator) !void {
            var machine = try init(allocator, layout_atlas, made_from, true);
            machine.deinit(allocator);
        }
    }.make, .{ testing.atlas(), &animator });
}

test "a directional state plays the direction nearest the facing angle, and a turn keeps its place" {
    var animator: Animator = .{ .facing = testing.name("facing") };
    animator.parameters.append(.{ .name = testing.name("facing"), .value = .{ .float = 10 } }) catch unreachable;
    var walk: Animator.State = .{ .name = testing.name("walk") };
    walk.directions.append(.{ .animation = testing.name("run"), .angle = 0 }) catch unreachable;
    walk.directions.append(.{ .animation = testing.name("jump"), .angle = 90 }) catch unreachable;
    walk.directions.append(.{ .animation = testing.name("run"), .angle = 180, .mirrored = true }) catch unreachable;
    animator.states.append(walk) catch unreachable;

    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    // Facing 10: right, run's first frame, as it is drawn.
    try std.testing.expectEqual(Frame{ .index = 1, .finished = false, .mirrored = false }, machine.findFrame().?);
    machine.advance(0.15);
    const into = machine.elapsed;
    try std.testing.expectEqual(@as(u32, 2), machine.findFrame().?.index);
    // Turned to face 170: left, run mirrored, its clock carrying on rather than starting over.
    try machine.setFloat(0, 170);
    machine.advance(0);
    try std.testing.expectEqual(Frame{ .index = 2, .finished = false, .mirrored = true }, machine.findFrame().?);
    try std.testing.expectEqual(into, machine.elapsed);
    // Facing -260, the short way round 100: up.
    try machine.setFloat(0, -260);
    machine.advance(0);
    try std.testing.expectEqual(@as(u32, 3), machine.findFrame().?.index);
}

test "a direction the atlas lacks is never played, and a facing that is no float faces right" {
    var animator: Animator = .{ .facing = testing.name("moving") };
    animator.parameters.append(.{ .name = testing.name("moving"), .value = .{ .bool = true } }) catch unreachable;
    var walk: Animator.State = .{ .name = testing.name("walk") };
    walk.directions.append(.{ .animation = testing.name("missing"), .angle = 0 }) catch unreachable;
    walk.directions.append(.{ .animation = testing.name("jump"), .angle = 90 }) catch unreachable;
    animator.states.append(walk) catch unreachable;
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var machine = try init(std.testing.allocator, testing.atlas(), &animator, true);
    defer machine.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(?u8, null), machine.facing);
    // Right is missing, so the nearest that plays: up.
    try std.testing.expectEqual(@as(u32, 3), machine.findFrame().?.index);
}
