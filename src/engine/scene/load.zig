//! Loading a scene asset: what an app builds its live world from.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const scene = @import("scene.zig");

const Scene = scene.Scene;
const Entity = scene.Scene.Entity;
const Prefabs = @import("Prefabs.zig");
const prefab = @import("prefab.zig");

const log = std.log.scoped(.scene);

/// Load the scene `handle` and make each prefab instance in it whole (`resolveInstances`), loading
/// each prefab it names once. What a game builds its live world from: entities as complete as if every
/// component were written on each, still naming their prefab (`findInstances`). Nothing is spawned — the
/// scene is authored data, and what each entity becomes is the game's.
///
/// A failure is logged with what it is about — the field and entity for a scene, the prefab and where
/// in it for a prefab (`Prefabs`) — since a bare `error.MissingField` is useless in a real file. Every
/// file is unloaded on every path: the scene keeps nothing pointing into them.
pub fn loadAsset(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Scene {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;

    var diagnostics: entities.Diagnostics = .{};
    var authored = Scene.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    defer authored.deinit();
    var prefabs: Prefabs = .init(allocator, assets);
    defer prefabs.deinit();
    var whole: Scene = .init(allocator);
    errdefer whole.deinit();
    try prefab.resolveInstances(&whole, &authored, &prefabs, .fail);
    return whole;
}
