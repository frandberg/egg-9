//! The registry's scenes, prefabs and animators served from their source files: an `Assets` over the
//! runtime's whose scene, prefab and animator entries read the file the registry names, and pass
//! everything else on — what the editor draws with, and the game it plays loads through
//! (`editor/CLAUDE.md`, assets). One the editor has just written is used at once, with no build.
//!
//! A handle the registry index does not name is passed on: a scene of another project, a fixture.
//! Loads are counted as the manager counts them: the first reads the file, the last unload frees it.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const assets_overlay = @import("assets_overlay.zig");
const RegistryIndex = @import("RegistryIndex.zig");

const Assets = engine.Assets;
const SceneHandle = engine.asset.SceneHandle;
const PrefabHandle = engine.asset.PrefabHandle;
const AnimatorHandle = engine.asset.AnimatorHandle;
const log = std.log.scoped(.editor);

const SourceAssets = @This();

allocator: std.mem.Allocator,
io: std.Io,
/// What everything else is served from: the runtime's.
inner: Assets,
/// Where each scene's and prefab's source is. Read on each load, so a registry reread is seen.
registry_index: *const RegistryIndex,
/// Each file read and not yet unloaded: its bytes and its loads.
held: std.AutoHashMapUnmanaged(engine.asset.Handle, Held) = .empty,

const Held = struct {
    bytes: []u8,
    loads: u32,
};

pub fn init(allocator: std.mem.Allocator, io: std.Io, inner: Assets, registry_index: *const RegistryIndex) SourceAssets {
    return .{ .allocator = allocator, .io = io, .inner = inner, .registry_index = registry_index };
}

pub fn deinit(self: *SourceAssets) void {
    var it = self.held.valueIterator();
    while (it.next()) |held| self.allocator.free(held.bytes);
    self.held.deinit(self.allocator);
}

/// The runtime's assets with the scenes, prefabs and animators served from source. `self` must not move while it
/// is in use.
pub fn assets(self: *SourceAssets) Assets {
    return .{ .ctx = self, .vtab = &vtab };
}

/// The source file of `handle`, if the registry names it — a path the caller owns.
fn findSource(self: *const SourceAssets, handle: engine.asset.Handle) !?[]u8 {
    const source = switch (handle) {
        .scene => |scene| if (RegistryIndex.find(RegistryIndex.Scene, self.registry_index.scenes, scene)) |entry| entry.source_path else return null,
        .prefab => |prefab| if (RegistryIndex.find(RegistryIndex.Prefab, self.registry_index.prefabs, prefab)) |entry| entry.source_path else return null,
        .animator => |animator| if (RegistryIndex.find(RegistryIndex.Animator, self.registry_index.animators, animator)) |entry| entry.source_path else return null,
        else => return null,
    };
    return try self.registry_index.makeSourcePath(self.allocator, source);
}

/// A load of `handle`: `false` when it is not served here and the inner one must answer.
fn load(self: *SourceAssets, handle: engine.asset.Handle) !bool {
    if (self.held.getPtr(handle)) |held| {
        held.loads += 1;
        return true;
    }
    const path = try self.findSource(handle) orelse return false;
    defer self.allocator.free(path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(asset.max_source_bytes)) catch |err| {
        if (err != error.OutOfMemory) log.warn("{s}: {t}", .{ path, err });
        return err;
    };
    errdefer self.allocator.free(bytes);
    try self.held.put(self.allocator, handle, .{ .bytes = bytes, .loads = 1 });
    return true;
}

fn bytesOf(self: *const SourceAssets, handle: engine.asset.Handle) ?[]const u8 {
    return (self.held.get(handle) orelse return null).bytes;
}

const vtab = assets_overlay.vtable(SourceAssets, "inner", Answers);

/// The entries answered here (`assets_overlay`); the rest pass to `inner`.
const Answers = struct {
    pub fn loadScene(ctx: *anyopaque, handle: SceneHandle) !void {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        if (!try self.load(.{ .scene = handle })) return self.inner.loadScene(handle);
    }

    pub fn sceneBytes(ctx: *anyopaque, handle: SceneHandle) ?[]const u8 {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        return self.bytesOf(.{ .scene = handle }) orelse self.inner.sceneBytes(handle);
    }

    pub fn loadPrefab(ctx: *anyopaque, handle: PrefabHandle) !void {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        if (!try self.load(.{ .prefab = handle })) return self.inner.loadPrefab(handle);
    }

    pub fn prefabBytes(ctx: *anyopaque, handle: PrefabHandle) ?[]const u8 {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        return self.bytesOf(.{ .prefab = handle }) orelse self.inner.prefabBytes(handle);
    }

    pub fn loadAnimator(ctx: *anyopaque, handle: AnimatorHandle) !void {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        if (!try self.load(.{ .animator = handle })) return self.inner.loadAnimator(handle);
    }

    pub fn animatorBytes(ctx: *anyopaque, handle: AnimatorHandle) ?[]const u8 {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        return self.bytesOf(.{ .animator = handle }) orelse self.inner.animatorBytes(handle);
    }

    /// A file served here is read by its load: there is nothing to wait for.
    pub fn wait(ctx: *anyopaque, handle: engine.asset.Handle) !void {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        if (!self.held.contains(handle)) return self.inner.wait(handle);
    }

    pub fn status(ctx: *anyopaque, handle: engine.asset.Handle) !Assets.Status {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        if (!self.held.contains(handle)) return self.inner.status(handle);
        return .ready;
    }

    pub fn unload(ctx: *anyopaque, handle: engine.asset.Handle) void {
        const self: *SourceAssets = @ptrCast(@alignCast(ctx));
        const held = self.held.getPtr(handle) orelse return self.inner.unload(handle);
        held.loads -= 1;
        if (held.loads > 0) return;
        self.allocator.free(held.bytes);
        _ = self.held.remove(handle);
    }
};

/// The runtime's `Assets` as far as prefabs go: counts what reaches it. Every other entry
/// is unreachable.
const FakeAssets = struct {
    loads: u32 = 0,
    unloads: u32 = 0,

    fn assets(self: *FakeAssets) Assets {
        return .{ .ctx = self, .vtab = &fake };
    }

    const fake = assets_overlay.fake(struct {
        pub fn loadPrefab(ctx: *anyopaque, _: PrefabHandle) !void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.loads += 1;
        }
        pub fn prefabBytes(_: *anyopaque, _: PrefabHandle) ?[]const u8 {
            return "built";
        }
        pub fn unload(ctx: *anyopaque, _: engine.asset.Handle) void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.unloads += 1;
        }
    });
};

test "a registered prefab is read from its source, counted, and anything else is the runtime's" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "prefabs");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "prefabs/coin.json", .data = "source bytes" });
    const directory = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(directory);
    var registry_index = try RegistryIndex.parse(std.testing.allocator, directory,
        \\[
        \\  { "name": "coin", "uuid": "00000000-0000-4000-8000-0000000000c1", "source_path": "prefabs/coin.json", "metadata": { "prefab": {} } }
        \\]
    );
    defer registry_index.deinit();

    var inner: FakeAssets = .{};
    var sources: SourceAssets = .init(std.testing.allocator, std.testing.io, inner.assets(), &registry_index);
    defer sources.deinit();
    const served = sources.assets();
    const coin: PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c1);
    const other: PrefabHandle = .fromInt(0x00000000_0000_4000_8000_0000000000c2);

    try served.loadPrefab(coin);
    try served.loadPrefab(coin);
    try std.testing.expectEqualStrings("source bytes", served.prefabBytes(coin).?);
    served.unload(.{ .prefab = coin });
    try std.testing.expect(served.prefabBytes(coin) != null);
    served.unload(.{ .prefab = coin });
    // Freed with its last unload, and none of it reached the runtime.
    try std.testing.expectEqual(@as(u32, 0), sources.held.count());
    try std.testing.expectEqual(@as(u32, 0), inner.loads + inner.unloads);

    try served.loadPrefab(other);
    try std.testing.expectEqualStrings("built", served.prefabBytes(other).?);
    served.unload(.{ .prefab = other });
    try std.testing.expectEqual(@as(u32, 1), inner.loads);
    try std.testing.expectEqual(@as(u32, 1), inner.unloads);
}

test "a registered animator is read from its source, and freed with its last unload" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(std.testing.io, "animators");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "animators/spinner.json", .data = "animator source" });
    const directory = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(directory);
    var registry_index = try RegistryIndex.parse(std.testing.allocator, directory,
        \\[
        \\  { "name": "spinner", "uuid": "00000000-0000-4000-8000-0000000000d1", "source_path": "animators/spinner.json", "metadata": { "animator": {} } }
        \\]
    );
    defer registry_index.deinit();

    var inner: FakeAssets = .{};
    var sources: SourceAssets = .init(std.testing.allocator, std.testing.io, inner.assets(), &registry_index);
    defer sources.deinit();
    const served = sources.assets();
    const spinner: AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_0000000000d1);

    try served.loadAnimator(spinner);
    try std.testing.expectEqualStrings("animator source", served.animatorBytes(spinner).?);
    served.unload(.{ .animator = spinner });
    try std.testing.expectEqual(@as(u32, 0), sources.held.count());
    try std.testing.expectEqual(@as(u32, 0), inner.loads + inner.unloads);
}
