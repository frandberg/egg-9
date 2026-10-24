//! Animators kept and run: each a sprite's `Animator`, reached by a handle the app keeps with its
//! entity. `update` moves every one on and shows its frame on its sprite (`SpriteSet.setFrame`); the
//! app tells one what is going on through `set`, a struct of its own a field per parameter.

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
    /// The sprite whose frame it shows.
    sprite: SpriteSet.Handle,
};

entries: utils.SlotMap(.animator, Entry),

pub fn init(allocator: std.mem.Allocator) AnimatorSet {
    return .{ .entries = .init(allocator) };
}

pub fn deinit(self: *AnimatorSet) void {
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

/// Every animator moved on by `dt` seconds (`Animator.advance`), the frame it shows set on its sprite in
/// `sprites`. One whose atlas `assets` no longer holds stands still.
pub fn update(self: *AnimatorSet, assets: *const AssetSet, sprites: *SpriteSet, dt: f32) void {
    var it = self.entries.iterator();
    while (it.next()) |entry| {
        const animated = entry.value;
        const atlas = assets.atlas(animated.atlas) orelse continue;
        animated.animator.advance(atlas, dt);
        const frame = animated.animator.findFrame(atlas) orelse continue;
        sprites.setFrame(animated.sprite, frame.index);
    }
}
