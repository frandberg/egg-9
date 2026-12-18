//! An animator, as authored: states, each a frame tag of a sprite's atlas played at a speed; the
//! parameters an app sets — a bool, a float or a trigger; and the transitions between the states on
//! them. An asset of its own (`asset.AnimatorHandle`), so entities of a kind share one — every enemy
//! animated alike — named by their `Animation` component. Read and written as a file by
//! `engine.scene` (`loadAnimator`, `saveAnimator`), as a scene is; run by a `StateMachine`.
//!
//! Plain data, so an editor edits it by reflection and the file says everything: names, not indices,
//! so a state or a parameter renamed or reordered is found by name when it runs.

const std = @import("std");
const core = @import("core");
const utils = @import("utils");

const Atlas = core.Assets.Atlas;

const Animator = @This();

/// How much an animator holds. Room for a character drawn in eight directions, each with eight
/// actions — idle, walk, attack, hurt, … — and each state's transitions in and out: a state per
/// direction and action is how a sprite animator turns. Fixed, so an animator stays plain data an editor
/// edits by reflection; a running machine holds only what its animator uses (`StateMachine`).
pub const max_states = 64;
pub const max_parameters = 16;
pub const max_transitions = 128;
/// Room for an action's trigger with a direction's two bounds on a float, and one more.
pub const max_conditions = 4;

/// A state's, a parameter's or a frame tag's name.
pub const Name = utils.BoundedString(32);

/// The first is where it starts.
states: utils.BoundedArray(State, max_states) = .{},
parameters: utils.BoundedArray(Parameter, max_parameters) = .{},
/// Tried in order: the first that applies is taken.
transitions: utils.BoundedArray(Transition, max_transitions) = .{},

pub const State = struct {
    /// A frame tag of the atlas the animated sprite is drawn from.
    name: Name,
    /// How fast it plays: 1 at the atlas's own frame durations.
    speed: f32 = 1,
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

/// The atlas frame the animator shows `seconds` into its first state, as it starts with nothing set —
/// what an editor previews — or `null` for no state, or one the atlas has no frame tag for.
pub fn findStartFrame(self: Animator, atlas: Atlas, seconds: f32) ?u32 {
    if (self.states.len == 0) return null;
    const start = self.states.constSlice()[0];
    const animation = atlas.animation(atlas.findAnimation(start.name.text()) orelse return null) orelse return null;
    return animation.findFrame(seconds * start.speed).index;
}
