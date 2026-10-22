//! The prefabs a scene's instances name, each loaded, parsed and unloaded once, and kept as its one
//! entity: what `scene.resolveInstances` makes instances whole from, whether it runs once at load or
//! every frame over a scene being edited.
//!
//! **A failure is kept too** — the prefab's own, not running out of memory — as the error it was,
//! and logged once — at the first ask, with where in the file it failed. Whoever asks again gets the
//! same error without the file being read again, so a scene redrawn every frame does not repeat the
//! failure every frame.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const scene = @import("scene.zig");

const Entity = scene.Scene.Entity;
const PrefabHandle = asset.PrefabHandle;
const log = std.log.scoped(.engine);

const Prefabs = @This();

allocator: std.mem.Allocator,
assets: core.Assets,
/// Each prefab asked for: its entity, or why it could not be had.
loaded: std.AutoArrayHashMapUnmanaged(PrefabHandle, anyerror!Entity) = .empty,

pub fn init(allocator: std.mem.Allocator, assets: core.Assets) Prefabs {
    return .{ .allocator = allocator, .assets = assets };
}

pub fn deinit(self: *Prefabs) void {
    self.loaded.deinit(self.allocator);
}

/// The prefab `handle`'s one entity, loaded the first time it is asked for. A prefab that cannot be
/// loaded or parsed fails with its error every time, and is logged the first. Running out of memory
/// says nothing of the prefab, so it is not kept: the next `get` loads it again.
pub fn get(self: *Prefabs, handle: PrefabHandle) !Entity {
    const slot = try self.loaded.getOrPut(self.allocator, handle);
    if (!slot.found_existing) {
        var diagnostics: entities.Diagnostics = .{};
        slot.value_ptr.* = self.load(handle, &diagnostics);
        if (slot.value_ptr.*) |_| {} else |err| {
            if (err == error.OutOfMemory) {
                _ = self.loaded.swapRemove(handle);
                return err;
            }
            log.warn("prefab {f}: {t} {f}", .{ handle, err, diagnostics });
        }
    }
    return slot.value_ptr.*;
}

/// The prefab `handle` changed — its file was written, or it came to exist: the next `get` loads it
/// again rather than answering what was kept, an entity or a failure.
pub fn forget(self: *Prefabs, handle: PrefabHandle) void {
    _ = self.loaded.swapRemove(handle);
}

/// Every prefab changed — the assets were reloaded (`Assets.revision`): each is loaded again the next
/// time it is asked for.
pub fn forgetAll(self: *Prefabs) void {
    self.loaded.clearRetainingCapacity();
}

/// Load, parse and unload the prefab file: the scene keeps nothing pointing into it.
fn load(self: *Prefabs, handle: PrefabHandle, diagnostics: *entities.Diagnostics) !Entity {
    try self.assets.loadPrefab(handle);
    defer self.assets.unload(.{ .prefab = handle });
    const bytes = self.assets.prefabBytes(handle) orelse return error.AssetNotLoaded;
    return scene.parsePrefab(self.allocator, bytes, diagnostics);
}
