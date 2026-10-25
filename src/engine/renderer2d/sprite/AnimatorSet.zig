//! Animators kept and run: each a sprite's `Animator`, reached by a handle the app keeps with its
//! entity. `update` moves every one on and reports which sprites now show another frame, for whoever
//! keeps the sprites to show (`Renderer2D.setFrame`); the app tells one what is going on through
//! `set`, a struct of its own a field per parameter.

const std = @import("std");
const asset = @import("asset");
const utils = @import("utils");

const AssetSet = @import("../../assets/AssetSet.zig");
const SpriteSet = @import("SpriteSet.zig");
const SpriteRef = @import("SpriteRef.zig");
const SpriteAnimation = @import("SpriteAnimation.zig");
const Animator = @import("Animator.zig");

const AnimatorSet = @This();

/// An animator's identity in an `AnimatorSet`.
pub const Handle = utils.SlotHandle(.animator);

pub const Entry = struct {
    animator: Animator,
    atlas: asset.AtlasHandle,
    /// The sprite whose frame it shows: the renderer's handle, which this set only carries.
    sprite: SpriteSet.Handle,
    /// The frame last reported for it, `null` before the first `update`.
    shown: ?u32 = null,
};

/// A sprite showing another frame after an `update`.
pub const FrameChange = struct {
    sprite: SpriteSet.Handle,
    frame: u32,
};

allocator: std.mem.Allocator,
entries: utils.SlotMap(.animator, Entry),
/// The last `update`'s changes, kept for their capacity.
changes: std.ArrayList(FrameChange) = .empty,

pub fn init(allocator: std.mem.Allocator) AnimatorSet {
    return .{ .allocator = allocator, .entries = .init(allocator) };
}

pub fn deinit(self: *AnimatorSet) void {
    self.changes.deinit(self.allocator);
    self.entries.deinit();
}

/// The animator `component` describes, playing on `sprite` from `ref`'s atlas, loaded into `assets` if
/// it was not. Errors: the atlas's load, and `Animator.init`'s.
pub fn add(self: *AnimatorSet, assets: *AssetSet, ref: SpriteRef, component: SpriteAnimation, sprite: SpriteSet.Handle) !Handle {
    const atlas = try assets.loadAtlas(ref.atlas);
    return self.entries.create(.{ .animator = try .init(atlas, component), .atlas = ref.atlas, .sprite = sprite });
}

/// A stale handle is logged and ignored: this is a cleanup path.
pub fn remove(self: *AnimatorSet, handle: Handle) void {
    self.entries.destroy(handle);
}

/// The animator `handle` names, or `null` once it is removed.
pub fn get(self: *const AnimatorSet, handle: Handle) ?*Entry {
    return self.entries.get(handle);
}

/// The animator's parameters set from `parameters`, a struct of the app's with a field per parameter
/// it sets — `.{ .grounded = on_floor, .speed = speed }` (`Animator.set`); `error.StaleHandle` for a
/// removed animator.
pub fn set(self: *AnimatorSet, handle: Handle, parameters: anytype) !void {
    try (try self.entries.validate(handle)).animator.set(parameters);
}

/// Every animator moved on by `dt` seconds (`Animator.advance`), and the sprites now showing another
/// frame than last reported — each one's first `update` reports it — valid until the next `update`.
/// One whose atlas `assets` no longer holds stands still.
pub fn update(self: *AnimatorSet, assets: *const AssetSet, dt: f32) ![]const FrameChange {
    self.changes.clearRetainingCapacity();
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const animated = entry.value;
        const atlas = assets.atlas(animated.atlas) orelse continue;
        animated.animator.advance(atlas, dt);
        const frame = animated.animator.findFrame(atlas) orelse continue;
        if (animated.shown == frame.index) continue;
        animated.shown = frame.index;
        try self.changes.append(self.allocator, .{ .sprite = animated.sprite, .frame = frame.index });
    }
    return self.changes.items;
}
