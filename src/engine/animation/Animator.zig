//! An animator, as authored: states, each a frame tag of a sprite's atlas played at a speed — or, a
//! directional state, one frame tag per direction, the one nearest a float parameter's angle
//! (`facing`) playing; the parameters an app sets — a bool, a float or a trigger; and the transitions
//! between the states on them. An asset of its own (`asset.AnimatorHandle`), so entities of a kind
//! share one — every enemy animated alike — named by their `Animation` component. Read and written as
//! a file by `engine.scene` (`loadAnimator`, `saveAnimator`), as a scene is; run by a `StateMachine`.
//!
//! Plain data, so an editor edits it by reflection and the file says everything: names, not indices,
//! so a state or a parameter renamed or reordered is found by name when it runs.

const std = @import("std");
const core = @import("core");
const utils = @import("utils");

const Atlas = core.Assets.Atlas;

const Animator = @This();

/// How much an animator holds. A character's actions — idle, walk, attack, hurt, … — are a state each,
/// its directions inside them (`State.directions`), so states and transitions count actions, not
/// actions times directions. Fixed, so an animator stays plain data an editor edits by reflection; a
/// running machine holds only what its animator uses (`StateMachine`).
pub const max_states = 32;
pub const max_parameters = 16;
pub const max_transitions = 64;
/// Room for an action's trigger, a bool and a float's two bounds.
pub const max_conditions = 4;
/// Eight directions, a sprite game's most.
pub const max_directions = 8;

/// A state's, a parameter's or a frame tag's name.
pub const Name = utils.BoundedString(32);

/// The first is where it starts.
states: utils.BoundedArray(State, max_states) = .{},
parameters: utils.BoundedArray(Parameter, max_parameters) = .{},
/// Tried in order: the first that applies is taken.
transitions: utils.BoundedArray(Transition, max_transitions) = .{},
/// The float parameter a directional state picks its direction by: an angle in degrees,
/// counterclockwise from the right (0 right, 90 up). Empty for none, when every directional state
/// plays the direction nearest 0.
facing: Name = .{},

pub const State = struct {
    /// What transitions name it by — and with no `directions`, the frame tag of the atlas the animated
    /// sprite is drawn from that it plays.
    name: Name,
    /// How fast it plays: 1 at the atlas's own frame durations.
    speed: f32 = 1,
    /// A directional state's frame tags, one per direction: the one nearest `facing`'s angle plays, and
    /// a turn while it plays carries on where the last left off rather than starting over. Empty for a
    /// state that plays `name` whichever way it faces.
    directions: utils.BoundedArray(Direction, max_directions) = .{},
};

/// One direction of a directional state.
pub const Direction = struct {
    /// The frame tag it plays.
    animation: Name,
    /// Its angle, in degrees counterclockwise from the right, as `facing` is.
    angle: f32 = 0,
    /// Played mirrored left to right: one direction's frames drawn for its mirror image — south-west as
    /// south-east turned over — so the atlas need not hold both.
    mirrored: bool = false,
};

pub const Parameter = struct {
    name: Name,
    /// Its kind, and a bool's or a float's value when the animator starts. A trigger starts unset.
    value: Value = .{ .bool = false },
};

/// A parameter's kind, and a bool's or a float's starting value: what a condition tests, and the
/// kind of the id the build generates for it (`asset.BoolParameter`, …).
pub const Value = union(enum) {
    bool: bool,
    float: f32,
    /// A one-shot: set by an app (`AnimatorSet.fire`), spent by the transition that reads it.
    trigger,
};

pub const Transition = struct {
    /// The state it leaves, or `null` for any.
    from: ?Name = null,
    to: Name,
    /// All of them must hold.
    when: utils.BoundedArray(Condition, max_conditions) = .{},
    /// Only once the state's animation has played every time it repeats: a landing played out.
    after_finish: bool = false,
};

pub const Condition = struct {
    parameter: Name,
    is: Check,
};

/// What a condition asks of its parameter: a bool set or unset, a float above or below a value, a
/// trigger fired. Asked of a parameter of another kind, it does not hold.
pub const Check = union(enum) {
    set,
    unset,
    above: f32,
    below: f32,
    fired,
};

/// A frame of an atlas, and whether it is drawn mirrored left to right.
pub const Frame = struct {
    index: u32,
    mirrored: bool = false,
};

/// The atlas frame the animator shows `seconds` into its first state, as it starts with nothing set —
/// facing its `facing` parameter's starting angle — what an editor previews; `null` for no state, or
/// one the atlas has no frame tag for.
pub fn findStartFrame(self: Animator, atlas: Atlas, seconds: f32) ?Frame {
    if (self.states.len == 0) return null;
    const start = self.states.constSlice()[0];
    const tag, const mirrored = if (start.directions.len == 0) .{ start.name.text(), false } else blk: {
        const direction = start.directions.constSlice()[findNearest(start.directions.constSlice(), self.findStartAngle())];
        break :blk .{ direction.animation.text(), direction.mirrored };
    };
    const animation = atlas.animation(atlas.findAnimation(tag) orelse return null) orelse return null;
    return .{ .index = animation.findFrame(seconds * start.speed).index, .mirrored = mirrored };
}

/// The angle the animator starts facing: its `facing` parameter's starting value, or 0.
fn findStartAngle(self: Animator) f32 {
    if (self.facing.text().len == 0) return 0;
    for (self.parameters.constSlice()) |parameter| {
        if (std.mem.eql(u8, parameter.name.text(), self.facing.text())) return switch (parameter.value) {
            .float => |angle| angle,
            else => 0,
        };
    }
    return 0;
}

/// The index of the direction nearest `angle` degrees, around the circle — the first of two as near.
/// `directions` is not empty.
pub fn findNearest(directions: []const Direction, angle: f32) usize {
    var nearest: usize = 0;
    var least = std.math.inf(f32);
    for (directions, 0..) |direction, index| {
        const apart = measureApart(direction.angle, angle);
        if (apart < least) {
            least = apart;
            nearest = index;
        }
    }
    return nearest;
}

/// How far apart two angles are, in degrees, the short way around: 0 to 180.
pub fn measureApart(a: f32, b: f32) f32 {
    const turned = @mod(a - b, 360);
    return @min(turned, 360 - turned);
}

test "the direction nearest an angle is found the short way around the circle" {
    const directions = [_]Direction{
        .{ .animation = try .fromText("s"), .angle = -90 },
        .{ .animation = try .fromText("se"), .angle = -30 },
        .{ .animation = try .fromText("ne"), .angle = 30 },
        .{ .animation = try .fromText("n"), .angle = 90 },
        .{ .animation = try .fromText("nw"), .angle = 150, .mirrored = true },
        .{ .animation = try .fromText("sw"), .angle = 210, .mirrored = true },
    };
    try std.testing.expectEqual(@as(usize, 0), findNearest(&directions, 270));
    try std.testing.expectEqual(@as(usize, 1), findNearest(&directions, -20));
    try std.testing.expectEqual(@as(usize, 5), findNearest(&directions, -160));
    try std.testing.expectEqual(@as(usize, 4), findNearest(&directions, 170));
    try std.testing.expectApproxEqAbs(@as(f32, 20), measureApart(350, 10), 1e-4);
}
