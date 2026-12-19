//! The gamepad vocabulary, exported as `Input.Gamepad`: a connected pad by its handle, its buttons and
//! axes by their place on the standard layout every family shares — two sticks, a d-pad, four face
//! buttons, two shoulders, two triggers, back, start and guide — and what a window system reports a
//! pad as (`State`, its `Change`s).
//!
//! **Buttons are named for where they sit, as `Key` is**: `south` is A on an Xbox pad, cross on a
//! PlayStation one and B on a Nintendo one, so a binding keeps its place under the thumb on every
//! family. What is printed there is the family's (`Family`), for a game's button glyphs.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const keys = @import("keys.zig");

/// A connected pad, minted by the window system when it connects and never reused: a pad unplugged
/// and plugged in again is a new handle, connected again, and a game gives it back to its player.
pub const Handle = utils.DistinctInt(.gamepad, u32);

/// How many pads are held at once. A window system reports no more than this connected; the rest are
/// reported once one goes.
pub const max_connected = 8;

pub const Button = enum {
    /// A on an Xbox pad, cross on a PlayStation one, B on a Nintendo one.
    south,
    /// B, circle, A.
    east,
    /// X, square, Y.
    west,
    /// Y, triangle, X.
    north,
    left_shoulder,
    right_shoulder,
    /// Down past the pad's own threshold; how far, through `Axis.left_trigger`.
    left_trigger,
    right_trigger,
    /// A stick pressed in.
    left_stick,
    right_stick,
    /// View, share, minus.
    back,
    /// Menu, options, plus.
    start,
    /// The pad's own button — Xbox, PS, home — where the system leaves it to the program.
    guide,
    dpad_up,
    dpad_down,
    dpad_left,
    dpad_right,
};

/// A stick's axes from -1 to 1, +x right and +y up; a trigger's from 0, released, to 1.
pub const Axis = enum { left_x, left_y, right_x, right_y, left_trigger, right_trigger };

pub const Stick = enum {
    left,
    right,

    /// The two axes the stick moves.
    pub fn axes(stick: Stick) struct { x: Axis, y: Axis } {
        return switch (stick) {
            .left => .{ .x = .left_x, .y = .left_y },
            .right => .{ .x = .right_x, .y = .right_y },
        };
    }
};

/// Whose labels a pad wears, for showing a player which button to press.
pub const Family = enum { xbox, playstation, nintendo, other };

/// What a pad is, reported with its connection and kept while it stays.
pub const Info = struct {
    family: Family = .other,
};

/// A pad's buttons and axes at one moment: what a window system reads, and what it reports the changes
/// of (`findChanges`). Sticks from -1 to 1 with +y up, triggers from 0 to 1.
pub const State = struct {
    buttons: std.EnumSet(Button) = .empty,
    axes: std.EnumArray(Axis, f32) = .initFill(0),
};

/// One thing that differs between two states: a button pressed or released, or an axis at a new value.
pub const Change = union(enum) {
    button: struct { button: Button, action: keys.KeyAction },
    axis: struct { axis: Axis, value: f32 },
};

/// Every change two states can differ by, at most.
pub const Changes = utils.BoundedArray(Change, std.enums.values(Button).len + std.enums.values(Axis).len);

/// What changed from `previous` to `next`: each button pressed or released, then each axis that moved,
/// in their declarations' order.
pub fn findChanges(previous: State, next: State) Changes {
    var changes: Changes = .{};
    for (std.enums.values(Button)) |button| {
        const was = previous.buttons.contains(button);
        const is = next.buttons.contains(button);
        if (was != is) changes.append(.{ .button = .{ .button = button, .action = if (is) .press else .release } }) catch unreachable; // `Changes` holds every button and axis
    }
    for (std.enums.values(Axis)) |axis| {
        const value = next.axes.get(axis);
        if (value != previous.axes.get(axis)) changes.append(.{ .axis = .{ .axis = axis, .value = value } }) catch unreachable;
    }
    return changes;
}

/// Where a stick's travel counts: nothing within `inner` of the center, all of it past `outer`. Both
/// from 0 to 1, `inner` less than `outer`. A worn stick rests off center, and few reach their rim on a
/// diagonal, which the defaults allow for.
pub const DeadZone = struct {
    inner: f32 = 0.2,
    outer: f32 = 0.95,
};

/// A stick's position with its dead zone removed: zero within the inner edge, its full length past
/// the outer, and between them rescaled from 0 to 1 in the direction it points — radially, so a stick
/// pushed along a diagonal is not pulled toward an axis, as a dead zone per axis would.
pub fn removeDeadZone(stick: math.Vec2f, dead_zone: DeadZone) math.Vec2f {
    std.debug.assert(0 <= dead_zone.inner and dead_zone.inner < dead_zone.outer and dead_zone.outer <= 1);
    const length = @sqrt(stick.x * stick.x + stick.y * stick.y);
    if (length <= dead_zone.inner) return .{ .x = 0, .y = 0 };
    const scaled = @min((length - dead_zone.inner) / (dead_zone.outer - dead_zone.inner), 1);
    return .{ .x = stick.x / length * scaled, .y = stick.y / length * scaled };
}

test "the changes between two states are each button that moved and each axis at a new value" {
    var previous: State = .{};
    previous.buttons.insert(.south);
    previous.buttons.insert(.left_shoulder);
    previous.axes.set(.left_x, 0.5);
    var next = previous;
    next.buttons.remove(.south);
    next.buttons.insert(.north);
    next.axes.set(.left_x, -0.25);
    next.axes.set(.right_trigger, 1);

    const changes = findChanges(previous, next);
    try std.testing.expectEqual(@as(usize, 4), changes.len);
    try std.testing.expectEqual(Change{ .button = .{ .button = .south, .action = .release } }, changes.buffer[0]);
    try std.testing.expectEqual(Change{ .button = .{ .button = .north, .action = .press } }, changes.buffer[1]);
    try std.testing.expectEqual(Change{ .axis = .{ .axis = .left_x, .value = -0.25 } }, changes.buffer[2]);
    try std.testing.expectEqual(Change{ .axis = .{ .axis = .right_trigger, .value = 1 } }, changes.buffer[3]);

    try std.testing.expectEqual(@as(usize, 0), findChanges(next, next).len);
}

test "every button and axis at once fits the changes" {
    var next: State = .{ .buttons = .full };
    for (std.enums.values(Axis)) |axis| next.axes.set(axis, 1);
    try std.testing.expectEqual(Changes.capacity, findChanges(.{}, next).len);
}

test "a dead zone is zero inside it, whole past its outer edge and rescaled between, along the stick" {
    const inner: f32 = 0.2;
    const outer: f32 = 0.9;
    const zone: DeadZone = .{ .inner = inner, .outer = outer };
    try std.testing.expectEqual(math.Vec2f{ .x = 0, .y = 0 }, removeDeadZone(.{ .x = 0.1, .y = -0.15 }, zone));
    // Past the outer edge: unit length, in the stick's own direction.
    const past = removeDeadZone(.{ .x = 0, .y = 0.95 }, zone);
    try std.testing.expectApproxEqAbs(@as(f32, 1), past.y, 1e-6);
    try std.testing.expectEqual(@as(f32, 0), past.x);
    // Halfway between the edges is half its length, its direction kept: a diagonal stays a diagonal.
    const half = (inner + outer) / 2;
    const diagonal = removeDeadZone(.{ .x = half * std.math.sqrt1_2, .y = half * std.math.sqrt1_2 }, zone);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5 * std.math.sqrt1_2), diagonal.x, 1e-6);
    try std.testing.expectApproxEqAbs(diagonal.x, diagonal.y, 1e-6);
    // Just past the inner edge is barely moving, not a jump to the inner edge's length.
    const edge = removeDeadZone(.{ .x = -(inner + 0.007), .y = 0 }, zone);
    try std.testing.expectApproxEqAbs(@as(f32, -0.01), edge.x, 1e-6);
}
