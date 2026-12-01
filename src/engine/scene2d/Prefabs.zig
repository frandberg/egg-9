//! The prefabs a scene's instances name, each loaded, parsed and unloaded once, and kept as its
//! entities (`scene2d.Prefab`): what `scene2d.resolveInstances` makes instances whole from, whether it
//! runs once at load or every frame over a scene being edited.
//!
//! **A failure is kept too** — the prefab's own, not running out of memory — as its error, and
//! logged once — at the first ask, with where in the file it failed. Whoever asks again gets the
//! same error without the file being read again, so a scene redrawn every frame does not repeat the
//! failure every frame.

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const storage = @import("../scene/storage/storage.zig");
const scene = @import("scene2d.zig");

const Prefab = @import("prefab.zig").Prefab;
const PrefabHandle = asset.PrefabHandle;
const log = std.log.scoped(.engine);

const Prefabs = @This();

allocator: std.mem.Allocator,
assets: core.Assets,
/// Each prefab asked for: its entities — one allocation each, so a prefab stays where it is while
/// another is asked for, as a nested one is mid-resolution — or why it could not be had.
loaded: std.AutoArrayHashMapUnmanaged(PrefabHandle, LoadError!*Prefab) = .empty,

pub fn init(allocator: std.mem.Allocator, assets: core.Assets) Prefabs {
    return .{ .allocator = allocator, .assets = assets };
}

pub fn deinit(self: *Prefabs) void {
    self.forgetAll();
    self.loaded.deinit(self.allocator);
}

/// The prefab `handle`, loaded the first time it is asked for, valid until it is forgotten. A prefab that cannot be
/// loaded or parsed fails with its error every time, and is logged the first. Running out of memory
/// says nothing of the prefab, so it is not kept: the next `get` loads it again.
/// What a prefab that cannot be had fails with: loading its file, and parsing and checking it
/// (`prefab.zig`'s `ParseError`).
pub const LoadError = core.Assets.Error || @import("prefab.zig").ParseError;

pub fn get(self: *Prefabs, handle: PrefabHandle) LoadError!*const Prefab {
    const slot = try self.loaded.getOrPut(self.allocator, handle);
    if (!slot.found_existing) {
        var diagnostics: storage.Diagnostics = .{};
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
    const kept = self.loaded.fetchSwapRemove(handle) orelse return;
    self.free(kept.value);
}

/// Every prefab changed — the assets were reloaded (`Assets.revision`): each is loaded again the next
/// time it is asked for.
pub fn forgetAll(self: *Prefabs) void {
    for (self.loaded.values()) |kept| self.free(kept);
    self.loaded.clearRetainingCapacity();
}

fn free(self: *Prefabs, kept: LoadError!*Prefab) void {
    const prefab = kept catch return;
    prefab.deinit();
    self.allocator.destroy(prefab);
}

/// Load, parse and unload the prefab file: the prefab keeps nothing pointing into it.
fn load(self: *Prefabs, handle: PrefabHandle, diagnostics: *storage.Diagnostics) !*Prefab {
    try self.assets.loadPrefab(handle);
    defer self.assets.unload(.{ .prefab = handle });
    try self.assets.wait(.{ .prefab = handle });
    const bytes = self.assets.prefabBytes(handle) orelse return error.AssetNotLoaded;
    const prefab = try self.allocator.create(Prefab);
    errdefer self.allocator.destroy(prefab);
    prefab.* = try scene.parsePrefab(self.allocator, bytes, diagnostics);
    return prefab;
}
