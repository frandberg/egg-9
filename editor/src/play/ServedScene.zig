//! The scene being edited, served to the game the editor plays as that scene's own asset: an `Assets`
//! over the editor's whose `loadScene` and `sceneBytes` answer the edited scene's handle with its save,
//! unsaved edits included, and pass everything else on — to the editor's own, which serve the maps as
//! painted (`TileEdits.assets()`) and every other scene and prefab from its source file
//! (`SourceAssets`).
//!
//! **Served, not handed.** A game is handed only the handle of the scene it starts on — the edited
//! one's — and loads its scenes itself (`engine.scene2d.load`), as any asset; the editor decides what that
//! load sees, as it does for the maps it paints. So the scene it starts on plays with its edits, and
//! one it goes on to plays as its file holds it.
//!
//! **The save is taken when play starts**, so a scene that cannot be saved does not play either, with
//! the save's diagnostics, rather than playing something the file could never hold.

const std = @import("std");
const engine = @import("egg-9");
const assets_overlay = @import("../assets/assets_overlay.zig");

const Assets = engine.Assets;
const SceneHandle = engine.asset.SceneHandle;

const ServedScene = @This();

allocator: std.mem.Allocator,
/// What everything else is served from: the editor's own.
inner: Assets,
/// The scene served, or `null` when the edited scene is not one the registry names — then nothing is
/// served from here, and every load is the inner one's.
handle: ?SceneHandle,
/// Its save: the bytes `sceneBytes` hands out.
bytes: []const u8,
/// Loads of it not yet unloaded, so an unload balances only a load of this one.
loads: u32 = 0,

/// Serve `bytes` — owned by `allocator`, freed by `deinit` — as `handle`.
pub fn init(allocator: std.mem.Allocator, inner: Assets, handle: ?SceneHandle, bytes: []const u8) ServedScene {
    return .{ .allocator = allocator, .inner = inner, .handle = handle, .bytes = bytes };
}

pub fn deinit(self: *ServedScene) void {
    self.allocator.free(self.bytes);
}

/// The editor's assets with this scene served. `self` must not move while it is in use.
pub fn assets(self: *ServedScene) Assets {
    return .{ .ctx = self, .vtab = &served };
}

fn serves(self: *const ServedScene, handle: SceneHandle) bool {
    const own = self.handle orelse return false;
    return own.eql(handle);
}

/// Whether `handle` is the scene served here, loaded through this.
fn isServed(self: *const ServedScene, handle: engine.asset.Handle) bool {
    return switch (handle) {
        .scene => |scene| self.serves(scene) and self.loads > 0,
        else => false,
    };
}

const served = assets_overlay.vtable(ServedScene, "inner", Answers);

/// The entries answered here (`assets_overlay`); the rest pass to `inner`.
const Answers = struct {
    pub fn loadScene(ctx: *anyopaque, handle: SceneHandle) !void {
        const self: *ServedScene = @ptrCast(@alignCast(ctx));
        if (!self.serves(handle)) return self.inner.loadScene(handle);
        self.loads += 1;
    }

    pub fn sceneBytes(ctx: *anyopaque, handle: SceneHandle) ?[]const u8 {
        const self: *ServedScene = @ptrCast(@alignCast(ctx));
        if (!self.serves(handle)) return self.inner.sceneBytes(handle);
        return if (self.loads > 0) self.bytes else null;
    }

    /// The scene served here is its save, held already: there is nothing to wait for.
    pub fn wait(ctx: *anyopaque, handle: engine.asset.Handle) !void {
        const self: *ServedScene = @ptrCast(@alignCast(ctx));
        if (!self.isServed(handle)) return self.inner.wait(handle);
    }

    pub fn status(ctx: *anyopaque, handle: engine.asset.Handle) !Assets.Status {
        const self: *ServedScene = @ptrCast(@alignCast(ctx));
        if (!self.isServed(handle)) return self.inner.status(handle);
        return .ready;
    }

    pub fn unload(ctx: *anyopaque, handle: engine.asset.Handle) void {
        const self: *ServedScene = @ptrCast(@alignCast(ctx));
        switch (handle) {
            .scene => |scene| if (self.serves(scene)) {
                self.loads -|= 1;
                return;
            },
            else => {},
        }
        self.inner.unload(handle);
    }
};

/// The editor's `Assets` as far as scenes go: counts what reaches it, holds nothing. Every other entry
/// is unreachable — the subject is which calls are answered here and which pass on.
const FakeAssets = struct {
    loads: u32 = 0,
    unloads: u32 = 0,

    fn assets(self: *FakeAssets) Assets {
        return .{ .ctx = self, .vtab = &vtab };
    }

    const vtab = assets_overlay.fake(struct {
        pub fn loadScene(ctx: *anyopaque, _: SceneHandle) !void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.loads += 1;
        }
        pub fn sceneBytes(_: *anyopaque, _: SceneHandle) ?[]const u8 {
            return "built";
        }
        pub fn unload(ctx: *anyopaque, _: engine.asset.Handle) void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.unloads += 1;
        }
    });
};

test "the edited scene is answered with its save, and any other scene is the editor's" {
    var inner: FakeAssets = .{};
    const edited: SceneHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b1);
    const other: SceneHandle = .fromInt(0x00000000_0000_4000_8000_0000000000b2);
    var scene = ServedScene.init(std.testing.allocator, inner.assets(), edited, try std.testing.allocator.dupe(u8, "edited"));
    defer scene.deinit();
    const passed = scene.assets();

    // Not loaded, not there — as a loaded asset would be.
    try std.testing.expectEqual(@as(?[]const u8, null), passed.sceneBytes(edited));
    try passed.loadScene(edited);
    try std.testing.expectEqualStrings("edited", passed.sceneBytes(edited).?);
    passed.unload(.{ .scene = edited });
    try std.testing.expectEqual(@as(?[]const u8, null), passed.sceneBytes(edited));

    try passed.loadScene(other);
    try std.testing.expectEqualStrings("built", passed.sceneBytes(other).?);
    passed.unload(.{ .scene = other });
    // Only the other scene's load and unload reached the editor's assets.
    try std.testing.expectEqual(@as(u32, 1), inner.loads);
    try std.testing.expectEqual(@as(u32, 1), inner.unloads);
}

test "with no scene to serve, every scene is the editor's" {
    var inner: FakeAssets = .{};
    var scene = ServedScene.init(std.testing.allocator, inner.assets(), null, try std.testing.allocator.dupe(u8, "edited"));
    defer scene.deinit();
    const passed = scene.assets();
    try passed.loadScene(.fromInt(0x00000000_0000_4000_8000_0000000000b1));
    try std.testing.expectEqual(@as(u32, 1), inner.loads);
}
