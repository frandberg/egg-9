//! The animation component: which animator an entity's sprite is animated by, and whether it plays.
//! The animator is an asset of its own (`asset.AnimatorHandle`), so entities of a kind share one.
//! Consumed by the animation system (`AnimatorSet`), which an entity's sprite's frame is the result of.

const std = @import("std");
const asset = @import("asset");

/// The animator, whose states are frame tags of the sprite's atlas.
animator: asset.AnimatorHandle,
/// Off holds its first state's first frame.
playing: bool = true,

/// What animating by this loads, appended to `handles`: its animator; the frames it plays are the
/// sprite's atlas, which the sprite lists (`scene2d.findAssets`).
pub fn listAssets(self: @This(), allocator: std.mem.Allocator, handles: *std.ArrayList(asset.Handle)) std.mem.Allocator.Error!void {
    try handles.append(allocator, .{ .animator = self.animator });
}
