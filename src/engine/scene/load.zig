//! Loading a scene asset: its file's bytes read into scene data, checked, every prefab instance made
//! whole, and the scene built from it.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const scene = @import("scenes.zig");

const SceneData = scene.SceneData;
const Prefabs = @import("Prefabs.zig");
const prefab = @import("prefab.zig");
const tags = @import("tags.zig");
const hierarchy = @import("hierarchy.zig");
const Hierarchy = hierarchy.Hierarchy;
const Scene = @import("scene.zig").Scene;
const findScreenConflict = @import("space.zig").findScreenConflict;

const log = std.log.scoped(.engine);

/// The scene asset `handle`, loaded and ready to spawn: its data read, checked and every prefab instance
/// made whole, its settings applied (`Scene.init`) — its entities not yet in any system, which
/// `Scene.spawned` and `Scene.instantiate` put there. `Id` is what the app calls its entities, which the
/// physics world's bodies name. Every file is unloaded on every path.
///
/// A scene that cannot be placed fails here rather than in the app: an entity without a tag
/// (`error.UntaggedEntity`) or a transform (`error.UntransformedEntity`), a parent naming nothing
/// (`error.UnknownParent`) or a cycle of parents (`error.ParentCycle`), an entity on the screen layer
/// with a body, light, tilemap or camera, or a screen anchor under a parent
/// (`error.ScreenEntityNotDrawable`), an override entry with a tag,
/// parent or prefab of its own (`checkOverrides`), a starting camera that is no camera
/// (`error.UnknownCamera`), a prefab that cannot be loaded or parsed, includes itself
/// (`error.PrefabCycle`) or nests too deep (`error.PrefabTooDeep`), and the loader's and
/// `SceneData.parse`'s own errors. Each is logged with what it is about — the field and entity, or the
/// prefab and where in it. An override entry that names no entity of its instance is skipped with a
/// warning.
pub fn load(comptime Id: type, allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !Scene(Id) {
    const data = try loadData(allocator, assets, handle);
    return Scene(Id).init(allocator, assets, data);
}

/// The scene asset `handle`'s data, each prefab instance in it made whole (`resolveInstances`), each
/// prefab it names loaded once: entities as complete as if every component were written on each,
/// still naming their prefab (`findInstances`), each instance with an entity under it for each of its
/// prefab's entities below the root (`deriveInstanceEntity`), and the scene's override entries
/// applied, not kept. Nothing is spawned: what the entities become is the app's, through
/// `Scene.instantiate`.
///
/// Every file is unloaded on every path: the data keeps nothing pointing into them.
fn loadData(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) !SceneData {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;

    var diagnostics: entities.Diagnostics = .{};
    var authored = SceneData.parse(allocator, bytes, &diagnostics) catch |err| {
        log.err("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    defer authored.deinit();
    if (tags.findUntagged(&authored)) |uuid| {
        log.err("scene {f}: entity {f} has no tag; every entity of a scene has one", .{ handle, uuid });
        return error.UntaggedEntity;
    }
    if (hierarchy.findUntransformed(&authored)) |uuid| {
        log.err("scene {f}: entity {f} has no transform; every entity of a scene has one", .{ handle, uuid });
        return error.UntransformedEntity;
    }
    scene.checkOverrides(&authored) catch |err| {
        log.err("scene {f}: {t}: an override entry names no prefab entity, or has a tag, parent or prefab of its own", .{ handle, err });
        return err;
    };
    var placed = Hierarchy.build(allocator, &authored, .fail) catch |err| {
        log.err("scene {f}: {t}: a parent names no entity of the scene, or parents form a cycle", .{ handle, err });
        return err;
    };
    placed.deinit();
    var prefabs: Prefabs = .init(allocator, assets);
    defer prefabs.deinit();
    var whole: SceneData = .init(allocator);
    errdefer whole.deinit();
    var resolution: prefab.Resolution = .{};
    defer resolution.deinit(allocator);
    try prefab.resolveInstances(&whole, &authored, &prefabs, .fail, &resolution);
    whole.settings.check(&whole) catch |err| {
        log.err("scene {f}: {t}: its settings' starting camera names no entity with a camera", .{ handle, err });
        return err;
    };
    var whole_placed = try Hierarchy.build(allocator, &whole, .fail);
    defer whole_placed.deinit();
    if (findScreenConflict(&whole, &whole_placed)) |uuid| {
        log.err("scene {f}: entity {f} is on the screen layer with a body, light, tilemap or camera, which only the world has, or has a screen anchor under a parent", .{ handle, uuid });
        return error.ScreenEntityNotDrawable;
    }
    for (resolution.stale.items) |stale| {
        if (stale.prefab) |nested| {
            log.warn("scene {f}: prefab {f}'s override entry {f} names no entity of its instance; skipped", .{ handle, nested, stale.entry });
        } else log.warn("scene {f}: override entry {f} names no entity of its instance; skipped", .{ handle, stale.entry });
    }
    return whole;
}
