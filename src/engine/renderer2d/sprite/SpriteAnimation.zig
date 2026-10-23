//! The engine's animation component: an animator — the animations an entity's sprite plays, each a
//! state, and the transitions between them on named parameters an app sets. Beside a `sprite`
//! component, whose atlas its states are frame tags of; the frame showing replaces the sprite's own,
//! which stays what shows when the animator cannot start.
//!
//! One clip is an animator of one state. A character is several — idle, run, jump — and transitions
//! saying when each plays: "to `jump` from any state when `grounded` is unset". The app then sets the
//! parameters (`Animator.set`) and never chooses a clip itself. States and parameters are named, not
//! indexed, so a re-export of the atlas in another order keeps them.

const utils = @import("utils");

pub const max_states = 8;
pub const max_parameters = 8;
pub const max_transitions = 8;
pub const max_conditions = 3;

/// A frame tag's, a parameter's or a state's name.
pub const Name = utils.BoundedString(32);

/// Every state it can be in; it starts in the first.
states: utils.BoundedArray(State, max_states) = .{},
/// What the app tells it, each with its starting value.
parameters: utils.BoundedArray(Parameter, max_parameters) = .{},
/// When it goes from one state to another, tried in order: the first that applies is taken.
transitions: utils.BoundedArray(Transition, max_transitions) = .{},
/// Off holds the first frame of whatever state it is in.
playing: bool = true,

/// One animation it plays.
pub const State = struct {
    /// A frame tag of the sprite's atlas (`asset.AtlasLayout.FrameTag`), which is also the state's
    /// name in a transition.
    name: Name,
    /// How fast it plays: 1 at its frames' own durations, 2 twice as fast.
    speed: f32 = 1,
};

/// A value an app sets and transitions test.
pub const Parameter = struct {
    name: Name,
    /// Its kind, and its value until the app sets one.
    value: Value = .{ .bool = false },
};

pub const Value = union(enum) {
    bool: bool,
    float: f32,
};

/// Going to `to` when every condition holds.
pub const Transition = struct {
    /// The state it goes from; `null` is any state.
    from: ?Name = null,
    to: Name,
    when: utils.BoundedArray(Condition, max_conditions) = .{},
    /// Only once the state's animation has finished — one that repeats a set number of times, as a
    /// landing does; one that loops forever never finishes.
    after_finish: bool = false,
};

/// A test of one parameter.
pub const Condition = struct {
    parameter: Name,
    is: Check,
};

pub const Check = union(enum) {
    /// A bool parameter that is true.
    set,
    /// A bool parameter that is false.
    unset,
    /// A float parameter greater than this.
    above: f32,
    /// A float parameter less than this.
    below: f32,
};
