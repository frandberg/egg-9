//! The prefabs the scene's instances name, each loaded once and kept parsed: what the editor makes its
//! view of the scene whole with (`instances.view`), and what an override copies from.
//!
//! Loaded through the editor's assets — the build's artifacts — since prefabs are not edited here yet.
//! A prefab that fails to load is logged once and remembered as missing, so its instances are drawn as
//! their own components rather than the failure repeating every frame.

const std = @import("std");
const engine = @import("egg-9");

const Entity = engine.scene.Entity;
const PrefabHandle = engine.asset.PrefabHandle;
const log = std.log.scoped(.editor);

const Prefabs = @This();

allocator: std.mem.Allocator,
assets: engine.Assets,
/// Each prefab asked for, or `null` for one that could not be loaded.
loaded: std.AutoArrayHashMapUnmanaged(PrefabHandle, ?Entity) = .empty,

pub fn init(allocator: std.mem.Allocator, assets: engine.Assets) Prefabs {
    return .{ .allocator = allocator, .assets = assets };
}

pub fn deinit(self: *Prefabs) void {
    self.loaded.deinit(self.allocator);
}

/// The prefab `handle`'s entity, loaded the first time it is asked for; `null` when it cannot be.
pub fn get(self: *Prefabs, handle: PrefabHandle) ?Entity {
    const slot = self.loaded.getOrPut(self.allocator, handle) catch return null;
    if (!slot.found_existing) {
        slot.value_ptr.* = engine.scene.loadPrefab(self.allocator, self.assets, handle) catch |err| blk: {
            log.warn("prefab {f}: {t}; its instances are drawn as their own components", .{ handle, err });
            break :blk null;
        };
    }
    return slot.value_ptr.*;
}
