//! Loading a scene asset: what an app builds its live world from.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const scene = @import("scene.zig");

const Scene = scene.Scene;
const Prefabs = @import("Prefabs.zig");
const prefab = @import("prefab.zig");
const tags = @import("tags.zig");
const hierarchy = @import("hierarchy.zig");
const Hierarchy = hierarchy.Hierarchy;

const log = std.log.scoped(.engine);

/// Load the scene `handle` and make each prefab instance in it whole (`resolveInstances`), loading
/// each prefab it names once. What an app builds its live world from: entities as complete as if every
/// component were written on each, still naming their prefab (`findInstances`), each instance with an
/// entity under it for each of its prefab's entities below the root (`deriveInstanceEntity`), and
/// the scene's override entries applied, not kept. Nothing is spawned — the scene is authored data, and
/// what each entity becomes is the app's.
///
/// A scene that cannot be placed fails here rather than in the app: an entity without a tag
/// (`error.UntaggedEntity`, `findUntagged`) or without a transform (`error.UntransformedEntity`,
/// `findUntransformed`), a parent naming nothing (`error.UnknownParent`) or a cycle of parents
/// (`error.ParentCycle`), or an override entry with a tag, parent or prefab of its own
/// (`checkOverrides`), or a starting camera that is no camera (`error.UnknownCamera`, `Settings.check`,
/// once instances are made whole). Where each is placed is the app's to ask, of a `Hierarchy`. An override entry
/// that names no entity of its instance is skipped with a warning.
///
/// A prefab that cannot be loaded or parsed fails the load too (`parsePrefab`'s errors, or the
/// loader's), as does one that includes itself (`error.PrefabCycle`) or nests too deep
/// (`error.PrefabTooDeep`), as do the loader's and `Scene.parse`'s own errors, and `error.AssetNotLoaded` for bytes
/// missing after the load.
///
/// A failure is logged with what it is about — the field and entity for a scene, the prefab and where
/// in it for a prefab (`Prefabs`) — since a bare `error.MissingField` is useless in a real file. Every
/// file is unloaded on every path: the scene keeps nothing pointing into them. An app that wants the
/// bytes kept calls `Scene.parse` itself.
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
    var whole: Scene = .init(allocator);
    errdefer whole.deinit();
    var resolution: prefab.Resolution = .{};
    defer resolution.deinit(allocator);
    try prefab.resolveInstances(&whole, &authored, &prefabs, .fail, &resolution);
    whole.settings.check(&whole) catch |err| {
        log.err("scene {f}: {t}: its settings' starting camera names no entity with a camera", .{ handle, err });
        return err;
    };
    for (resolution.stale.items) |stale| {
        if (stale.prefab) |nested| {
            log.warn("scene {f}: prefab {f}'s override entry {f} names no entity of its instance; skipped", .{ handle, nested, stale.entry });
        } else log.warn("scene {f}: override entry {f} names no entity of its instance; skipped", .{ handle, stale.entry });
    }
    return whole;
}
