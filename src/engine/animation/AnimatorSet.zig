//! The animation system: a state machine per animated sprite, reached by a handle the app keeps with
//! its entity. `update` moves every one on and reports which sprites now show another frame, for
//! whoever keeps the sprites to show (`Renderer2D.setFrame`); the app tells one what is going on by its
//! animator's typed parameter ids — `setBool`, `setFloat`, `fire` — which the build generates
//! (`asset_names.<animator>_parameters`). Owns its machines and their resolved clips: an update reads
//! nothing outside it.

const std = @import("std");
const asset = @import("asset");
const core = @import("core");
const utils = @import("utils");
const Animator = @import("Animator.zig");
const StateMachine = @import("StateMachine.zig");

const AnimatorSet = @This();

/// An animated sprite's identity in the set.
pub const Handle = utils.SlotHandle(.animator);
/// The sprite whose frame a machine shows: the renderer's handle, which this set only carries.
pub const SpriteHandle = utils.SlotHandle(.sprite);

const Entry = struct {
    machine: StateMachine,
    /// Its animator, which a parameter id must name.
    animator: asset.AnimatorHandle,
    sprite: SpriteHandle,
    /// The frame last reported for it, `null` before the first `update`.
    shown: ?Shown = null,
};

const Shown = struct { frame: u32, mirrored: bool };

/// A sprite showing another frame after an `update`, or the same one turned over: a directional
/// state's mirrored direction draws its frames mirrored left to right.
pub const FrameChange = struct {
    sprite: SpriteHandle,
    frame: u32,
    mirrored: bool = false,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.animator, Entry),
/// The last `update`'s changes, kept for their capacity.
changes: std.ArrayList(FrameChange) = .empty,

pub fn init(allocator: std.mem.Allocator) AnimatorSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *AnimatorSet) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| entry.value.machine.deinit(self.allocator);
    self.entries.deinit();
    self.changes.deinit(self.allocator);
}

/// `animator` — the asset `handle` — running on `sprite`, its states' clips resolved in `atlas`, the
/// atlas the sprite is drawn from. Errors: `StateMachine.init`'s.
pub fn add(self: *AnimatorSet, atlas: core.Assets.Atlas, animator: *const Animator, handle: asset.AnimatorHandle, playing: bool, sprite: SpriteHandle) StateMachine.InitError!Handle {
    var machine = try StateMachine.init(self.allocator, atlas, animator, playing);
    errdefer machine.deinit(self.allocator);
    return self.entries.create(.{ .machine = machine, .animator = handle, .sprite = sprite });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *AnimatorSet, handle: Handle) void {
    var entry = self.entries.take(handle) catch |err| {
        std.log.scoped(.engine).err("remove of animator {f}: {t}", .{ handle, err });
        return;
    };
    entry.machine.deinit(self.allocator);
}

/// What setting a parameter refuses: a removed or never-issued handle, a parameter of another
/// animator, and `StateMachine.ParameterError`.
pub const ParameterError = error{ HandleStale, HandleInvalid, ParameterOfAnotherAnimator } || StateMachine.ParameterError;

/// The bool parameter `parameter` of the animated sprite `handle` set to `value`, read by the next
/// `update`. `error.HandleStale` for a removed one, `error.ParameterOfAnotherAnimator` for a parameter of
/// another animator, and `StateMachine.setBool`'s.
pub fn setBool(self: *AnimatorSet, handle: Handle, parameter: asset.BoolParameter, value: bool) ParameterError!void {
    try (try self.findMachine(handle, parameter.animator)).setBool(parameter.index, value);
}

/// A float parameter set, as `setBool` sets a bool.
pub fn setFloat(self: *AnimatorSet, handle: Handle, parameter: asset.FloatParameter, value: f32) ParameterError!void {
    try (try self.findMachine(handle, parameter.animator)).setFloat(parameter.index, value);
}

/// A trigger set, until the transition that reads it is taken. Errors as `setBool`'s.
pub fn fire(self: *AnimatorSet, handle: Handle, trigger: asset.Trigger) ParameterError!void {
    try (try self.findMachine(handle, trigger.animator)).fire(trigger.index);
}

fn findMachine(self: *AnimatorSet, handle: Handle, animator: asset.AnimatorHandle) !*StateMachine {
    const entry = try self.entries.validate(handle);
    if (!entry.animator.eql(animator)) return error.ParameterOfAnotherAnimator;
    return &entry.machine;
}

/// Every machine moved on by `dt` seconds (`StateMachine.advance`), and the sprites now showing
/// another frame than last reported, or the same mirrored the other way — each one's first `update` reports it — valid until the next
/// `update`.
pub fn update(self: *AnimatorSet, dt: f32) std.mem.Allocator.Error![]const FrameChange {
    self.changes.clearRetainingCapacity();
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const animated = entry.value;
        animated.machine.advance(dt);
        const frame = animated.machine.findFrame() orelse continue;
        const shown: Shown = .{ .frame = frame.index, .mirrored = frame.mirrored };
        if (animated.shown) |last| if (std.meta.eql(last, shown)) continue;
        animated.shown = shown;
        try self.changes.append(self.allocator, .{ .sprite = animated.sprite, .frame = frame.index, .mirrored = frame.mirrored });
    }
    return self.changes.items;
}

test "a frame is reported when it changes, and a parameter of another animator is refused" {
    const layout: asset.AtlasLayout = .{
        .frames = &.{
            .{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .duration = 100 },
            .{ .filename = "b", .frame = .{ .x = 1, .y = 0, .w = 1, .h = 1 }, .duration = 100 },
        },
        .meta = .{ .image = "p.png", .size = .{ .w = 2, .h = 1 }, .frameTags = &.{.{ .name = "spin", .from = 0, .to = 1 }} },
    };
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };
    var animator: Animator = .{};
    animator.states.append(.{ .name = try .fromText("spin") }) catch unreachable;
    animator.parameters.append(.{ .name = try .fromText("on"), .value = .{ .bool = false } }) catch unreachable;
    const own: asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);
    const other: asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_000000000002);

    var set: AnimatorSet = .init(std.testing.allocator);
    defer set.deinit();
    const sprite: SpriteHandle = .{ .index = 3, .generation = 0 };
    const handle = try set.add(atlas, &animator, own, true, sprite);

    // The first update reports the frame it starts on; the next, still within it, nothing.
    try std.testing.expectEqualSlices(FrameChange, &.{.{ .sprite = sprite, .frame = 0 }}, try set.update(0.05));
    try std.testing.expectEqual(@as(usize, 0), (try set.update(0.01)).len);
    try std.testing.expectEqualSlices(FrameChange, &.{.{ .sprite = sprite, .frame = 1 }}, try set.update(0.05));

    try set.setBool(handle, .{ .animator = own, .index = 0 }, true);
    try std.testing.expectError(error.ParameterOfAnotherAnimator, set.setBool(handle, .{ .animator = other, .index = 0 }, true));
    set.remove(handle);
    try std.testing.expectError(error.HandleStale, set.setBool(handle, .{ .animator = own, .index = 0 }, true));
}

test "the same frame turned over is reported: a directional state's mirrored direction" {
    const layout: asset.AtlasLayout = .{
        .frames = &.{.{ .filename = "a", .frame = .{ .x = 0, .y = 0, .w = 1, .h = 1 } }},
        .meta = .{ .image = "p.png", .size = .{ .w = 1, .h = 1 }, .frameTags = &.{.{ .name = "walk_e", .from = 0, .to = 0 }} },
    };
    const atlas: core.Assets.Atlas = .{ .page = .next(), .layout = &layout, .pixels_per_unit = 1, .filter = .nearest };
    var animator: Animator = .{ .facing = try .fromText("facing") };
    animator.parameters.append(.{ .name = try .fromText("facing"), .value = .{ .float = 0 } }) catch unreachable;
    var walk: Animator.State = .{ .name = try .fromText("walk") };
    walk.directions.append(.{ .animation = try .fromText("walk_e"), .angle = 0 }) catch unreachable;
    walk.directions.append(.{ .animation = try .fromText("walk_e"), .angle = 180, .mirrored = true }) catch unreachable;
    animator.states.append(walk) catch unreachable;
    const own: asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);

    var set: AnimatorSet = .init(std.testing.allocator);
    defer set.deinit();
    const sprite: SpriteHandle = .{ .index = 1, .generation = 0 };
    const handle = try set.add(atlas, &animator, own, true, sprite);
    try std.testing.expectEqualSlices(FrameChange, &.{.{ .sprite = sprite, .frame = 0 }}, try set.update(0.01));
    try set.setFloat(handle, .{ .animator = own, .index = 0 }, 180);
    try std.testing.expectEqualSlices(FrameChange, &.{.{ .sprite = sprite, .frame = 0, .mirrored = true }}, try set.update(0.01));
    try std.testing.expectEqual(@as(usize, 0), (try set.update(0.01)).len);
}
