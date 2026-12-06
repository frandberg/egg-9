//! Which kind a scene asset is, asked before choosing what to load it into.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");

/// What `loadFormat` fails with: loading the file, and a file that is no scene of either kind
/// (`asset.scene.ReadFormatError`).
pub const LoadFormatError = core.Assets.Error || asset.scene.ReadFormatError;

/// The kind of scene the asset `handle` is — `.scene2d` or `.scene3d` — read from its file's `"format"`
/// alone: what an app with scenes of both kinds asks before loading one into a `World2D` or a `World3D`.
/// Blocks until the file is loaded; the file is unloaded on every path.
///
/// A file naming no kind of scene is `error.SceneFileUnrecognized`, and one that is not JSON
/// `error.SceneMalformed`.
pub fn loadFormat(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) LoadFormatError!asset.scene.Format {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    try assets.wait(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    return asset.scene.readFormat(arena.allocator(), bytes);
}
