//! A scene asset requested without blocking: its file, the prefabs its instances name and everything
//! its entities draw, collide and animate with, each started as soon as it is known and polled, until
//! the scene is whole and every asset spawning it loads is ready — so that `World2D.init` on it waits
//! for nothing. What an app holds while a level loads behind the one it plays.
//!
//! ```
//! var next = try engine.scene.SceneLoad.start(allocator, assets, audio, asset_names.cave);
//! // each update, until it answers:
//! if (try next.poll()) |cave| {
//!     world = try engine.World2D.init(allocator, assets, &renderer, audio, cave);
//!     next.deinit();
//! }
//! ```

const std = @import("std");
const core = @import("core");
const asset = @import("asset");
const AssetSet = @import("../assets/AssetSet.zig");
const scenes = @import("scene2d.zig");
const Prefabs = @import("Prefabs.zig");
const load_file = @import("load.zig");
const dependencies = @import("dependencies.zig");
const tile_quads = @import("../renderer2d/tilemap/quads.zig");
const rigs = @import("../rig2d/rigs.zig");

const Scene2D = scenes.Scene2D;
const SceneLoad = @This();

allocator: std.mem.Allocator,
handle: asset.SceneHandle,
/// Everything started, one reference each, given back in `deinit` — by then the world holds its own.
assets: AssetSet,
/// The prefabs, each read once its file is ready: what the scene is made whole from.
prefabs: Prefabs,
/// Every prefab started, in the order its instances were found.
started_prefabs: std.ArrayList(asset.PrefabHandle) = .empty,
stage: Stage = .file,
/// The scene, once its file and its prefabs were read.
scene: ?Scene2D = null,
/// Whether the world it is for plays sound: without, its sources' sounds are not loaded, as the world
/// loads none.
plays_sound: bool,

const Stage = enum {
    /// The scene's file is loading.
    file,
    /// The prefabs its instances name are loading, and those they nest once each is read.
    prefabs,
    /// What its entities name is loading, and the atlases its drawn maps and rigs name once each is read.
    assets,
    ready,
};

/// What `start` fails with: the scene's load, refused at once (`Assets`).
pub const StartError = core.Assets.Error;
/// What `poll` fails with: a load's error, and the scene's rules, as `scene2d.load` fails.
pub const PollError = load_file.LoadError;

/// Start loading the scene `handle`, through `assets`, for a world whose sources play through `audio`
/// — the `World2D.init` it is for — or play nothing with none, when no sound of it is loaded. Nothing
/// waits; `poll` moves it on.
pub fn start(allocator: std.mem.Allocator, assets: core.Assets, audio: ?core.Audio, handle: asset.SceneHandle) StartError!SceneLoad {
    var set: AssetSet = .init(allocator, assets);
    errdefer set.deinit();
    try set.start(.{ .scene = handle });
    return .{ .allocator = allocator, .handle = handle, .assets = set, .prefabs = .init(allocator, assets), .plays_sound = audio != null };
}

/// The scene, if `poll` made it, and every reference this load took, given back.
pub fn deinit(self: *SceneLoad) void {
    if (self.scene) |*whole| whole.deinit();
    self.started_prefabs.deinit(self.allocator);
    self.prefabs.deinit();
    self.assets.deinit();
    self.* = undefined;
}

/// The load moved on as far as it goes without waiting: `null` while anything is still loading; the
/// scene once it is whole and everything spawning it loads is ready — this load's, valid until
/// `deinit`; or what failed — a load's error, or a rule of the scene's (`scene2d.load`), logged where it
/// was found. Call it each update.
pub fn poll(self: *SceneLoad) PollError!?*const Scene2D {
    while (true) {
        if (try self.assets.status() == .loading) return null;
        switch (self.stage) {
            .file => {
                try self.startPrefabs();
                self.stage = .prefabs;
            },
            .prefabs => if (try self.startNestedPrefabs() == 0) {
                self.scene = try load_file.resolveFile(self.allocator, &self.prefabs, self.handle, self.bytes());
                var handles: std.ArrayList(asset.Handle) = .empty;
                defer handles.deinit(self.allocator);
                try dependencies.findAssets(self.allocator, &self.scene.?, &handles);
                for (handles.items) |handle| {
                    if (handle == .sound and !self.plays_sound) continue;
                    try self.assets.start(handle);
                }
                self.stage = .assets;
            },
            .assets => if (try self.startReadAssets() == 0) {
                self.stage = .ready;
            },
            .ready => return &self.scene.?,
        }
    }
}

/// The scene's file, ready.
fn bytes(self: *const SceneLoad) []const u8 {
    return self.assets.assets.sceneBytes(self.handle).?;
}

/// The prefabs the scene's file names, started. A file that cannot be parsed starts none: making the
/// scene whole reports why.
fn startPrefabs(self: *SceneLoad) !void {
    var file = Scene2D.parse(self.allocator, self.bytes(), null) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return,
    };
    defer file.deinit();
    var instances = file.constQuery(&.{.prefab});
    while (instances.next()) |instance| try self.startPrefab(instance.prefab.*);
}

/// The prefabs nested in each prefab read so far, started; how many were new. A prefab that cannot
/// be had nests nothing: making the scene whole reports why.
fn startNestedPrefabs(self: *SceneLoad) !usize {
    const known = self.started_prefabs.items.len;
    // Only those known before: one started here is not ready, and reading it would wait.
    for (0..known) |index| {
        const outer = self.prefabs.get(self.started_prefabs.items[index]) catch |err| switch (err) {
            error.OutOfMemory => |e| return e,
            else => continue,
        };
        var nested = outer.file.constQuery(&.{.prefab});
        while (nested.next()) |instance| try self.startPrefab(instance.prefab.*);
    }
    return self.started_prefabs.items.len - known;
}

fn startPrefab(self: *SceneLoad, handle: asset.PrefabHandle) !void {
    for (self.started_prefabs.items) |started| if (started.eql(handle)) return;
    try self.started_prefabs.ensureUnusedCapacity(self.allocator, 1);
    try self.assets.start(.{ .prefab = handle });
    self.started_prefabs.appendAssumeCapacity(handle);
}

/// What each drawn map and each rig names beside itself — the atlases they draw from — started now
/// it is read; how many were new.
fn startReadAssets(self: *SceneLoad) !usize {
    var handles: std.ArrayList(asset.Handle) = .empty;
    defer handles.deinit(self.allocator);
    var drawn = self.scene.?.constQuery(&.{.tilemap});
    while (drawn.next()) |entity| {
        const map = self.assets.tilemap(entity.tilemap.map) orelse continue;
        try tile_quads.listMapAssets(map, self.allocator, &handles);
    }
    var rigged = self.scene.?.constQuery(&.{.rig});
    while (rigged.next()) |entity| {
        const rig = self.assets.rig(entity.rig.rig) orelse continue;
        try rigs.Rig.listRigAssets(rig, self.allocator, &handles);
    }
    var started: usize = 0;
    for (handles.items) |handle| {
        if (self.assets.holds(handle)) continue;
        try self.assets.start(handle);
        started += 1;
    }
    return started;
}
