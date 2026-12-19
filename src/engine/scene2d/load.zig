//! Loading a scene asset: its file's bytes read into a `Scene2D`, checked, and every prefab instance made
//! whole.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const storage = @import("../scene/storage/storage.zig");
const scene = @import("scene2d.zig");

const Scene2D = scene.Scene2D;
const Prefabs = @import("Prefabs.zig");
const prefab = @import("prefab.zig");
const tags = @import("../scene/tags.zig");
const hierarchy = @import("../scene/hierarchy.zig");
const Hierarchy = hierarchy.Hierarchy(Scene2D);
const findScreenConflict = @import("space.zig").findScreenConflict;
const Source = @import("../audio/Source.zig");

const log = std.log.scoped(.engine);

/// What `load` fails with: loading the file, reading it, the scene's rules — an entity untagged or
/// placed nowhere, an override entry, a parent or a starting camera naming nothing, a screen entity
/// with what only the world has, a source the mixer would not play — and resolving its prefab instances.
pub const LoadError = core.Assets.Error || storage.LoadError || prefab.ResolveError || Hierarchy.BuildError || Source.CheckError || error{
    EntityUntagged,
    EntityUntransformed,
    OverridePathEmpty,
    OverrideWithStructure,
    CameraUnknown,
    ScreenEntityNotDrawable,
};

/// The scene asset `handle`, deserialized: its data read and checked, each prefab instance in it made
/// whole (`resolveInstances`), each prefab it names loaded once — entities as complete as if every
/// component were written on each, still naming their prefab (`findInstances`), each instance with an
/// entity under it for each of its prefab's entities below the root (`deriveInstanceEntity`), and the
/// scene's override entries applied, not kept. Nothing is spawned: what the entities become is the
/// app's, or `engine.World2D`'s. The caller owns the result. Every file is unloaded on every path: the
/// scene keeps nothing pointing into them.
///
/// A scene that cannot be placed fails here rather than in the app: an entity without a tag
/// (`error.EntityUntagged`) or a transform (`error.EntityUntransformed`), a parent naming nothing
/// (`error.ParentUnknown`) or a cycle of parents (`error.ParentCycle`), an entity on the screen layer
/// with a body, light, tilemap or camera, or a screen anchor under a parent
/// (`error.ScreenEntityNotDrawable`), a source the mixer would not play — its volume, its pitch, its
/// spatial range (`error.SourceVolumeOutOfRange`, `SourcePitchOutOfRange`, `SourceSpatialRangeInvalid`),
/// an instance's from its prefab included — an override entry with a tag,
/// parent or prefab of its own (`checkOverrides`), a starting camera that is no camera
/// (`error.CameraUnknown`), a prefab that cannot be loaded or parsed, includes itself
/// (`error.PrefabCycle`) or nests too deep (`error.PrefabTooDeep`), and the loader's and
/// `Scene2D.parse`'s own errors. Each is logged with what it is about — the field and entity, or the
/// prefab and where in it. An override entry that names no entity of its instance is skipped with a
/// warning.
pub fn load(allocator: std.mem.Allocator, assets: core.Assets, handle: asset.SceneHandle) LoadError!Scene2D {
    try assets.loadScene(handle);
    defer assets.unload(.{ .scene = handle });
    try assets.wait(.{ .scene = handle });
    const bytes = assets.sceneBytes(handle) orelse return error.AssetNotLoaded;
    var prefabs: Prefabs = .init(allocator, assets);
    defer prefabs.deinit();
    return resolveFile(allocator, &prefabs, handle, bytes);
}

/// The scene file `bytes`, `handle`'s, read and checked and its instances made whole from `prefabs`,
/// as `load` makes it: what a load that has the bytes already — `SceneLoad` — finishes with. Fails as
/// `load` does, each failure logged.
pub fn resolveFile(allocator: std.mem.Allocator, prefabs: *Prefabs, handle: asset.SceneHandle, bytes: []const u8) LoadError!Scene2D {
    var diagnostics: storage.Diagnostics = .{};
    var authored = Scene2D.parse(allocator, bytes, &diagnostics) catch |err| {
        if (err != error.OutOfMemory) log.warn("scene {f}: {t} {f}", .{ handle, err, diagnostics });
        return err;
    };
    defer authored.deinit();
    if (tags.findUntagged(Scene2D, &authored)) |uuid| {
        log.warn("scene {f}: entity {f} has no tag; every entity of a scene has one", .{ handle, uuid });
        return error.EntityUntagged;
    }
    if (hierarchy.findUntransformed(Scene2D, &authored)) |uuid| {
        log.warn("scene {f}: entity {f} has no transform; every entity of a scene has one", .{ handle, uuid });
        return error.EntityUntransformed;
    }
    scene.checkOverrides(&authored) catch |err| {
        log.warn("scene {f}: {t}: an override entry names no prefab entity, or has a tag, parent or prefab of its own", .{ handle, err });
        return err;
    };
    var placed = Hierarchy.build(allocator, &authored, .fail) catch |err| {
        if (err != error.OutOfMemory) log.warn("scene {f}: {t}: a parent names no entity of the scene, or parents form a cycle", .{ handle, err });
        return err;
    };
    placed.deinit();
    var whole: Scene2D = .init(allocator);
    errdefer whole.deinit();
    var resolution: prefab.Resolution = .{};
    defer resolution.deinit(allocator);
    try prefab.resolveInstances(&whole, &authored, prefabs, .fail, &resolution);
    whole.settings.check(&whole) catch |err| {
        log.warn("scene {f}: {t}: its settings' starting camera names no entity with a camera", .{ handle, err });
        return err;
    };
    var whole_placed = try Hierarchy.build(allocator, &whole, .fail);
    defer whole_placed.deinit();
    if (findScreenConflict(&whole, &whole_placed)) |uuid| {
        log.warn("scene {f}: entity {f} is on the screen layer with a body, light, tilemap or camera, which only the world has, or has a screen anchor under a parent", .{ handle, uuid });
        return error.ScreenEntityNotDrawable;
    }
    var sources = whole.constQuery(&.{.source});
    while (sources.next()) |entity| entity.source.check() catch |err| {
        log.warn("scene {f}: entity {f} has a source the mixer would not play ({t}): a volume, pitch or spatial range out of its bounds", .{ handle, entity.uuid, err });
        return err;
    };
    for (resolution.stale.items) |stale| {
        if (stale.prefab) |nested| {
            log.warn("scene {f}: prefab {f}'s override entry {f} names no entity of its instance; skipped", .{ handle, nested, stale.entry });
        } else log.warn("scene {f}: override entry {f} names no entity of its instance; skipped", .{ handle, stale.entry });
    }
    return whole;
}
