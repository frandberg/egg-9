//! Undo and redo for a scene of either kind (`History(Scene)`, over its store): every change recorded as what each entity it touched was before and
//! after, what its settings were if they changed, what its collections, its authoring (`Authoring`) and
//! each animator being edited were if they changed, and what each tilemap a brush stroke painted was
//! (`editor/CLAUDE.md`, undo by diffing).
//!
//! A session (`begin`, then `commit`) records everything that differs between its `Subject` at its
//! start and at its end as one command — created, destroyed or edited, compared by
//! `engine.scene.storage.eql` — and nothing when nothing does. A stroke's cells before and after
//! (`recordTiles`) join the open session. Whether the scene is saved is a place in the history
//! (`isDirty`).

const std = @import("std");
const engine = @import("egg-9");
const math = engine.math;
const TileEdits = @import("TileEdits.zig");
const AnimatorEdits = @import("AnimatorEdits.zig");
const Collections = @import("Collections.zig");
const Authoring = @import("Authoring.zig");

const EntityUuid = engine.asset.EntityUuid;
const Animator = engine.animation.Animator;

/// Undo and redo for a scene of the kind `Scene` — `scene2d.Scene2D` or `scene3d.Scene3D`, a store.
pub fn History(comptime Scene: type) type {
    return struct {
        const Self = @This();
        const Entity = Scene.Entity;
        const Settings = @FieldType(Scene, "settings");

        /// One entity's change: `null` before is a creation, `null` after a destruction.
        pub const Change = struct { uuid: EntityUuid, before: ?Entity, after: ?Entity };
        /// One tilemap's cells before and after a stroke.
        pub const TileChange = struct { map: engine.asset.TilemapHandle, before: []u16, after: []u16 };
        /// The scene's settings before and after a command that changed them.
        pub const SettingsChange = struct { before: Settings, after: Settings };
        /// The scene's collections before and after a command that changed them, each a copy the command owns.
        pub const CollectionsChange = struct { before: Collections, after: Collections };
        /// What the editor kept of how the document is authored before and after a command that changed it,
        /// each a copy the command owns.
        pub const AuthoringChange = struct { before: Authoring, after: Authoring };
        /// One animator's value before and after a command that changed it.
        pub const AnimatorChange = struct { animator: engine.asset.AnimatorHandle, before: Animator, after: Animator };
        pub const Command = struct {
            changes: []Change,
            tiles: []TileChange,
            settings: ?SettingsChange = null,
            collections: ?CollectionsChange = null,
            authoring: ?AuthoringChange = null,
            animators: []AnimatorChange = &.{},
        };

        /// What a session diffs and an undo or a redo writes back: the scene, and what is edited beside it —
        /// the tilemaps a stroke paints, its authoring, and a scene's collections and the animators being
        /// edited, `null` for a prefab, which has neither.
        pub const Subject = struct {
            scene: *Scene,
            tiles: ?*TileEdits = null,
            collections: ?*Collections = null,
            authoring: ?*Authoring = null,
            animators: ?*AnimatorEdits = null,
        };

        /// The oldest commands are dropped past this many.
        pub const depth = 256;

        allocator: std.mem.Allocator,
        commands: std.ArrayList(Command) = .empty,
        /// `commands[0..done]` are applied; the rest are what `redo` can bring back.
        done: usize = 0,
        /// `done` when the scene was last saved, or `null` once that state has left the history — undone
        /// past and replaced, or dropped off the bottom — after which only a save makes it clean again.
        saved_at: ?usize = 0,
        /// The scene as it was when the open session began; `null` when none is open.
        snapshot: ?std.AutoArrayHashMapUnmanaged(EntityUuid, Entity) = null,
        /// The scene's settings when the open session began.
        snapshot_settings: Settings = .{},
        /// The scene's collections when the open session began — a prefab has none.
        snapshot_collections: ?Collections = null,
        /// Its authoring when the open session began.
        snapshot_authoring: ?Authoring = null,
        /// Each animator being edited when the open session began. One seeded during the session is not in it,
        /// being no change.
        snapshot_animators: std.AutoArrayHashMapUnmanaged(engine.asset.AnimatorHandle, Animator) = .empty,
        /// Strokes reported during the open session, recorded with it when it commits.
        pending_tiles: std.ArrayList(TileChange) = .empty,

        /// What `undo` and `redo` fail with: an entity brought back or replaced, and out of memory.
        pub const RestoreError = engine.scene.storage.PutError || engine.scene.storage.ReplaceError;

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            if (self.snapshot) |*snapshot| snapshot.deinit(self.allocator);
            if (self.snapshot_collections) |*snapshot| snapshot.deinit();
            if (self.snapshot_authoring) |*snapshot| snapshot.deinit();
            self.snapshot_animators.deinit(self.allocator);
            for (self.commands.items) |command| self.free(command);
            self.commands.deinit(self.allocator);
            for (self.pending_tiles.items) |change| self.freeTiles(change);
            self.pending_tiles.deinit(self.allocator);
        }

        fn free(self: *Self, command: Command) void {
            if (command.collections) |change| {
                var before = change.before;
                before.deinit();
                var after = change.after;
                after.deinit();
            }
            if (command.authoring) |change| {
                var before = change.before;
                before.deinit();
                var after = change.after;
                after.deinit();
            }
            self.allocator.free(command.changes);
            for (command.tiles) |change| self.freeTiles(change);
            self.allocator.free(command.tiles);
            self.allocator.free(command.animators);
        }

        fn freeTiles(self: *Self, change: TileChange) void {
            self.allocator.free(change.before);
            self.allocator.free(change.after);
        }

        /// Forget everything — a scene reloaded from disk starts a history of its own — and call that
        /// state saved.
        pub fn reset(self: *Self) void {
            if (self.snapshot) |*snapshot| snapshot.deinit(self.allocator);
            self.snapshot = null;
            if (self.snapshot_collections) |*snapshot| snapshot.deinit();
            self.snapshot_collections = null;
            if (self.snapshot_authoring) |*snapshot| snapshot.deinit();
            self.snapshot_authoring = null;
            self.snapshot_animators.clearRetainingCapacity();
            for (self.commands.items) |command| self.free(command);
            self.commands.clearRetainingCapacity();
            for (self.pending_tiles.items) |change| self.freeTiles(change);
            self.pending_tiles.clearRetainingCapacity();
            self.done = 0;
            self.saved_at = 0;
        }

        /// Open a session over `subject` as it is now. A no-op while one is open.
        pub fn begin(self: *Self, subject: Subject) std.mem.Allocator.Error!void {
            if (self.snapshot != null) return;
            const scene = subject.scene;
            var snapshot: std.AutoArrayHashMapUnmanaged(EntityUuid, Entity) = .empty;
            errdefer snapshot.deinit(self.allocator);
            try snapshot.ensureTotalCapacity(self.allocator, scene.count());
            for (scene.uuids()) |uuid| snapshot.putAssumeCapacity(uuid, scene.entity(uuid).?);
            self.snapshot_animators.clearRetainingCapacity();
            errdefer self.snapshot_animators.clearRetainingCapacity();
            if (subject.animators) |animators| for (animators.animators.keys(), animators.animators.values()) |handle, held| {
                if (held) |edited| try self.snapshot_animators.put(self.allocator, handle, edited.animator);
            };
            self.snapshot_collections = if (subject.collections) |held| try held.clone(self.allocator) else null;
            errdefer if (self.snapshot_collections) |*held| {
                held.deinit();
                self.snapshot_collections = null;
            };
            self.snapshot_authoring = if (subject.authoring) |held| try held.clone(self.allocator) else null;
            self.snapshot = snapshot;
            self.snapshot_settings = scene.settings;
        }

        /// A brush stroke on `map`: its cells before and after, copied. Recorded with the open session
        /// when it commits.
        pub fn recordTiles(self: *Self, map: engine.asset.TilemapHandle, before: []const u16, after: []const u16) std.mem.Allocator.Error!void {
            const before_copy = try self.allocator.dupe(u16, before);
            errdefer self.allocator.free(before_copy);
            const after_copy = try self.allocator.dupe(u16, after);
            errdefer self.allocator.free(after_copy);
            try self.pending_tiles.append(self.allocator, .{ .map = map, .before = before_copy, .after = after_copy });
        }

        /// Close the open session, recording what it changed as one command — nothing, if nothing did.
        /// A no-op with no session open.
        pub fn commit(self: *Self, subject: Subject) std.mem.Allocator.Error!void {
            var snapshot = self.snapshot orelse return;
            const scene = subject.scene;
            const collections = subject.collections;
            var snapshot_collections = self.snapshot_collections;
            self.snapshot_collections = null;
            var snapshot_authoring = self.snapshot_authoring;
            self.snapshot_authoring = null;
            // Whichever copy the command does not take is freed here, as the scene's snapshot is.
            var kept_collections = false;
            var kept_authoring = false;
            defer {
                snapshot.deinit(self.allocator);
                self.snapshot = null;
                self.snapshot_animators.clearRetainingCapacity();
                if (!kept_collections) if (snapshot_collections) |*held| held.deinit();
                if (!kept_authoring) if (snapshot_authoring) |*held| held.deinit();
            }
            var changes: std.ArrayList(Change) = .empty;
            errdefer changes.deinit(self.allocator);
            var it = snapshot.iterator();
            while (it.next()) |entry| {
                const after = scene.entity(entry.key_ptr.*);
                if (after != null and engine.scene.storage.eql(Entity, entry.value_ptr.*, after.?)) continue;
                try changes.append(self.allocator, .{ .uuid = entry.key_ptr.*, .before = entry.value_ptr.*, .after = after });
            }
            for (scene.uuids()) |uuid| {
                if (snapshot.contains(uuid)) continue;
                try changes.append(self.allocator, .{ .uuid = uuid, .before = null, .after = scene.entity(uuid).? });
            }
            const settings: ?SettingsChange = if (engine.scene.storage.eql(Settings, self.snapshot_settings, scene.settings)) null else .{ .before = self.snapshot_settings, .after = scene.settings };
            const collections_changed = if (snapshot_collections) |*before| if (collections) |after| !before.eql(after) else false else false;
            const authoring_changed = if (snapshot_authoring) |*before| if (subject.authoring) |after| !before.eql(after) else false else false;
            var animator_changes: std.ArrayList(AnimatorChange) = .empty;
            errdefer animator_changes.deinit(self.allocator);
            if (subject.animators) |animators| for (self.snapshot_animators.keys(), self.snapshot_animators.values()) |handle, before| {
                const edited = animators.get(handle) orelse continue;
                if (engine.scene.storage.eql(Animator, before, edited.animator)) continue;
                try animator_changes.append(self.allocator, .{ .animator = handle, .before = before, .after = edited.animator });
            };
            if (changes.items.len == 0 and self.pending_tiles.items.len == 0 and settings == null and !collections_changed and !authoring_changed and animator_changes.items.len == 0) return;
            // Room first, so nothing below fails once the command owns what it records.
            try self.commands.ensureUnusedCapacity(self.allocator, 1);
            var collections_after: ?Collections = if (collections_changed) try collections.?.clone(self.allocator) else null;
            errdefer if (collections_after) |*after| after.deinit();
            var authoring_after: ?Authoring = if (authoring_changed) try subject.authoring.?.clone(self.allocator) else null;
            errdefer if (authoring_after) |*after| after.deinit();
            const owned = try changes.toOwnedSlice(self.allocator);
            errdefer self.allocator.free(owned);
            const animators_owned = try animator_changes.toOwnedSlice(self.allocator);
            errdefer self.allocator.free(animators_owned);
            const tiles = try self.pending_tiles.toOwnedSlice(self.allocator);
            const collections_change: ?CollectionsChange = if (collections_after) |after| .{ .before = snapshot_collections.?, .after = after } else null;
            kept_collections = collections_change != null;
            const authoring_change: ?AuthoringChange = if (authoring_after) |after| .{ .before = snapshot_authoring.?, .after = after } else null;
            kept_authoring = authoring_change != null;
            self.push(.{ .changes = owned, .tiles = tiles, .settings = settings, .collections = collections_change, .authoring = authoring_change, .animators = animators_owned });
        }

        /// Record `command` after the commands applied. The room for it is the caller's to make.
        fn push(self: *Self, command: Command) void {
            // A new command ends every redo: those states can no longer be reached.
            for (self.commands.items[self.done..]) |dropped| self.free(dropped);
            self.commands.shrinkRetainingCapacity(self.done);
            if (self.saved_at) |saved| if (saved > self.done) {
                self.saved_at = null;
            };
            if (self.commands.items.len == depth) {
                self.free(self.commands.orderedRemove(0));
                self.done -= 1;
                if (self.saved_at) |saved| self.saved_at = if (saved == 0) null else saved - 1;
            }
            self.commands.appendAssumeCapacity(command);
            self.done += 1;
        }

        /// Take the last command back. Commits an open session first, so an edit in progress is the
        /// thing undone rather than lost.
        pub fn undo(self: *Self, subject: Subject) RestoreError!void {
            try self.commit(subject);
            if (self.done == 0) return;
            const scene = subject.scene;
            const command = self.commands.items[self.done - 1];
            var index = command.changes.len;
            while (index > 0) {
                index -= 1;
                try restore(scene, command.changes[index].uuid, command.changes[index].before);
            }
            if (subject.tiles) |tiles| {
                index = command.tiles.len;
                while (index > 0) {
                    index -= 1;
                    tiles.setCells(command.tiles[index].map, command.tiles[index].before);
                }
            }
            if (command.settings) |settings| scene.settings = settings.before;
            if (command.collections) |change| if (subject.collections) |held| try restoreCollections(held, &change.before);
            if (command.authoring) |change| if (subject.authoring) |held| try restoreAuthoring(held, &change.before);
            if (subject.animators) |animators| for (command.animators) |change| animators.set(change.animator, change.before);
            self.done -= 1;
        }

        pub fn redo(self: *Self, subject: Subject) RestoreError!void {
            try self.commit(subject);
            if (self.done == self.commands.items.len) return;
            const scene = subject.scene;
            const command = self.commands.items[self.done];
            for (command.changes) |change| try restore(scene, change.uuid, change.after);
            if (subject.tiles) |tiles| for (command.tiles) |change| tiles.setCells(change.map, change.after);
            if (command.settings) |settings| scene.settings = settings.after;
            if (command.collections) |change| if (subject.collections) |held| try restoreCollections(held, &change.after);
            if (command.authoring) |change| if (subject.authoring) |held| try restoreAuthoring(held, &change.after);
            if (subject.animators) |animators| for (command.animators) |change| animators.set(change.animator, change.after);
            self.done += 1;
        }

        /// Make `collections` hold exactly `value`, a copy of it: the command keeps its own.
        fn restoreCollections(collections: *Collections, value: *const Collections) !void {
            const copy = try value.clone(collections.allocator);
            collections.deinit();
            collections.* = copy;
        }

        /// Make `authoring` hold exactly `value`, a copy of it: the command keeps its own.
        fn restoreAuthoring(authoring: *Authoring, value: *const Authoring) !void {
            const copy = try value.clone(authoring.allocator);
            authoring.deinit();
            authoring.* = copy;
        }

        pub fn canUndo(self: *const Self) bool {
            return self.done > 0;
        }

        pub fn canRedo(self: *const Self) bool {
            return self.done < self.commands.items.len;
        }

        /// The scene was just saved: this point in the history is clean.
        pub fn markSaved(self: *Self) void {
            self.saved_at = self.done;
        }

        /// Whether the scene differs from what was last saved — undoing back to the save point makes it
        /// clean again, which a flag set on every edit could not tell.
        pub fn isDirty(self: *const Self) bool {
            return self.saved_at != self.done;
        }

        /// Make the scene hold `value` for `uuid`: gone if `null`, else exactly it, under the same uuid.
        fn restore(scene: *Scene, uuid: EntityUuid, value: ?Entity) !void {
            const entity = value orelse {
                _ = scene.destroy(uuid);
                return;
            };
            if (scene.contains(uuid)) try scene.replace(uuid, entity) else try scene.put(uuid, entity);
        }
    };
}

const Scene2D = engine.scene2d.Scene2D;

fn at(x: f32) math.Transform2D {
    return .{ .position = .{ .x = x, .y = 0, .z = 0 } };
}

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a deletion undone brings back the same entity, under the same uuid" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = at(7), .tag = try .fromText("crate") });
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(.{ .scene = &scene });
    const before = scene.entity(testUuid(1)).?;
    _ = scene.destroy(testUuid(1));
    try history.commit(.{ .scene = &scene });

    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(engine.scene.storage.eql(Scene2D.Entity, before, scene.entity(testUuid(1)).?));
    try history.redo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(!scene.contains(testUuid(1)));
}

test "every change in one session is one step back" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = at(0) });
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    // A drag: the value passes through three before the hand lets go.
    try history.begin(.{ .scene = &scene });
    for ([_]f32{ 1, 2, 3 }) |x| scene.get(testUuid(1), .transform).?.position.x = x;
    try history.commit(.{ .scene = &scene });

    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expectEqual(@as(f32, 0), scene.get(testUuid(1), .transform).?.position.x);
    try std.testing.expect(!history.canUndo());
}

test "a session that changed nothing records nothing" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("same") });
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(.{ .scene = &scene });
    // Rewritten with the same text and garbage past it, as a field edited twice can leave: a different
    // undefined tail, no different value. (Debug fills `undefined` with one pattern, so the tail is
    // poked by hand or the two would agree byte for byte anyway.)
    const tag = scene.get(testUuid(1), .tag).?;
    tag.* = try .fromText("same");
    tag.bytes.buffer[6] = 'z';
    try history.commit(.{ .scene = &scene });
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.isDirty());
}

test "a settings change is one step back, and forward again, beside the entities' own" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();
    var history = History(Scene2D).init(gpa);
    defer history.deinit();

    try history.begin(.{ .scene = &scene });
    scene.settings.gravity = .{ .x = 0, .y = -30 };
    try history.commit(.{ .scene = &scene });
    try std.testing.expect(history.canUndo());
    try std.testing.expect(history.isDirty());

    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expectEqual(@as(f32, -9.8), scene.settings.gravity.y);
    try history.redo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expectEqual(@as(f32, -30), scene.settings.gravity.y);
}

test "a new edit after an undo ends the redo" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = at(0) });
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    for ([_]f32{ 1, 2 }) |x| {
        try history.begin(.{ .scene = &scene });
        scene.get(testUuid(1), .transform).?.position.x = x;
        try history.commit(.{ .scene = &scene });
    }
    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(history.canRedo());
    try history.begin(.{ .scene = &scene });
    try scene.put(testUuid(2), .{});
    try history.commit(.{ .scene = &scene });
    try std.testing.expect(!history.canRedo());
}

test "undoing back to the save point makes the scene clean, and past it dirty again" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = at(0) });
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(.{ .scene = &scene });
    scene.get(testUuid(1), .transform).?.position.x = 1;
    try history.commit(.{ .scene = &scene });
    history.markSaved();
    try history.begin(.{ .scene = &scene });
    scene.get(testUuid(1), .transform).?.position.x = 2;
    try history.commit(.{ .scene = &scene });
    try std.testing.expect(history.isDirty());

    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(!history.isDirty());
    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(history.isDirty());
    try history.redo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expect(!history.isDirty());
}

test "a stroke is one step back, and forward again" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    var tiles = try TileEdits.testing.edits(gpa);
    defer tiles.deinit();
    const map = TileEdits.testing.handle;
    const edited = tiles.get(map).?;

    // A stroke over two frames' sessions, as the brush makes one: painted across both, recorded when
    // the button comes up.
    const before = try gpa.dupe(u16, edited.cells);
    defer gpa.free(before);
    try history.begin(.{ .scene = &scene });
    _ = tiles.paint(map, 1, 0, 1);
    try history.commit(.{ .scene = &scene });
    try history.begin(.{ .scene = &scene });
    _ = tiles.paint(map, 0, 0, 0);
    try history.recordTiles(map, before, edited.cells);
    try history.commit(.{ .scene = &scene });

    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expectEqualSlices(u16, &.{ 1, 0, 1 }, edited.cells);
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.isDirty());
    try history.redo(.{ .scene = &scene, .tiles = &tiles });
    try std.testing.expectEqualSlices(u16, &.{ 0, 1, 1 }, edited.cells);
    try std.testing.expect(history.isDirty());
}

/// Two gestures, one with a stroke, recorded, undone and redone, all through `allocator`.
fn recordUndoRedo(allocator: std.mem.Allocator) !void {
    var scene = Scene2D.init(allocator);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .transform = at(0) });
    var history = History(Scene2D).init(allocator);
    defer history.deinit();
    var tiles = try TileEdits.testing.edits(allocator);
    defer tiles.deinit();
    const map = TileEdits.testing.handle;
    const edited = tiles.get(map).?;

    try history.begin(.{ .scene = &scene });
    scene.get(testUuid(1), .transform).?.position.x = 1;
    try scene.put(testUuid(2), .{});
    try history.commit(.{ .scene = &scene });
    try history.begin(.{ .scene = &scene });
    const before = try allocator.dupe(u16, edited.cells);
    defer allocator.free(before);
    _ = tiles.paint(map, 1, 0, 1);
    try history.recordTiles(map, before, edited.cells);
    try history.commit(.{ .scene = &scene });
    try history.undo(.{ .scene = &scene, .tiles = &tiles });
    try history.redo(.{ .scene = &scene, .tiles = &tiles });
}

test "a command that cannot be recorded frees what it holds, once, wherever memory runs out" {
    // Every allocation made to fail in turn: a commit that frees a command's changes twice, or loses
    // them, fails here.
    try std.testing.checkAllAllocationFailures(std.testing.allocator, recordUndoRedo, .{});
}

test "an animator's edit is one step back and forward again, and one seeded during a session is none" {
    const gpa = std.testing.allocator;
    var scene = Scene2D.init(gpa);
    defer scene.deinit();
    var animators = try AnimatorEdits.testing.edits(gpa);
    defer animators.deinit();
    var history = History(Scene2D).init(gpa);
    defer history.deinit();
    const handle = AnimatorEdits.testing.handle;
    const subject: History(Scene2D).Subject = .{ .scene = &scene, .animators = &animators };

    try history.begin(subject);
    animators.get(handle).?.animator.states.slice()[0].speed = 3;
    try history.commit(subject);
    try std.testing.expect(history.isDirty());
    try history.undo(subject);
    try std.testing.expectEqual(@as(f32, 1), animators.get(handle).?.animator.states.constSlice()[0].speed);
    try std.testing.expect(!history.isDirty());
    try history.redo(subject);
    try std.testing.expectEqual(@as(f32, 3), animators.get(handle).?.animator.states.constSlice()[0].speed);

    // Read for the first time mid-session: what it is then is where it starts, not an edit.
    const other: engine.asset.AnimatorHandle = .fromInt(0x00000000_0000_4000_8000_0000000000ab);
    try history.begin(subject);
    try animators.seed(other, "/nowhere/other.json", AnimatorEdits.testing.source);
    try history.commit(subject);
    try history.undo(subject);
    try std.testing.expectEqual(@as(f32, 1), animators.get(handle).?.animator.states.constSlice()[0].speed);
    try std.testing.expectEqual(@as(usize, 1), animators.get(other).?.animator.states.len);
}

test "a 3D scene's edit and its settings are one step back and forward again" {
    const Scene3D = engine.scene3d.Scene3D;
    const gpa = std.testing.allocator;
    var scene = Scene3D.init(gpa);
    defer scene.deinit();
    var history = History(Scene3D).init(gpa);
    defer history.deinit();
    const before: math.Transform3D = .{ .position = .{ .x = 1, .y = 2, .z = 3 } };
    try scene.put(testUuid(1), .{ .tag = try .fromText("crate"), .transform = before });

    try history.begin(.{ .scene = &scene });
    scene.get(testUuid(1), .transform).?.rotation = math.Quat.fromEuler(.{ .x = 0, .y = 0.5, .z = 0 });
    scene.settings.environment.exposure = 2;
    try history.commit(.{ .scene = &scene });
    const after = scene.entity(testUuid(1)).?;

    try history.undo(.{ .scene = &scene });
    try std.testing.expectEqual(before, scene.constGet(testUuid(1), .transform).?.*);
    try std.testing.expectEqual(@as(f32, 1), scene.settings.environment.exposure);
    try history.redo(.{ .scene = &scene });
    try std.testing.expect(engine.scene.storage.eql(Scene3D.Entity, after, scene.entity(testUuid(1)).?));
    try std.testing.expectEqual(@as(f32, 2), scene.settings.environment.exposure);
}
