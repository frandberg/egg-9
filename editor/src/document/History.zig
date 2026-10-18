//! Undo and redo for a scene: every change, recorded as what each touched entity was before and after
//! — and what each tilemap a brush stroke painted was.

const std = @import("std");
const engine = @import("egg-9");
const TileEdits = @import("TileEdits.zig");

const EntityUuid = engine.asset.EntityUuid;

/// The undo history of a `Scene(Components)`.
///
/// **Changes are found by diffing, not reported.** A *session* snapshots the whole scene when it
/// opens and, when it commits, records every entity that differs — created, destroyed or edited — as
/// one command. So nothing that edits the scene has to remember to tell the history: an inspector
/// drag, a duplicate, a delete, a paste, a gizmo drag are all caught the same way, and a new kind of
/// edit is undoable the day it is written. The cost is a copy and a compare of every entity per
/// session — a few hundred bytes each, which an editor's scene affords many times over per frame.
///
/// **A session spans a gesture, not a frame.** The editor opens one before the UI is built and commits
/// once no widget is held, so dragging a value for two seconds is one step back, not one per frame.
/// A session that changed nothing records nothing.
///
/// **Entities compare by `scene.eql`**, never `std.meta.eql`, which reads a `BoundedString`'s undefined
/// tail and would see an edit in every unchanged name.
///
/// **Tile edits are reported, not diffed.** A map's cells live outside the scene, in the editor's
/// `TileEdits`, and copying every map each gesture to diff it would be the one cost here that grows with
/// a level. The brush knows exactly when a stroke starts and ends, so it hands over the cells before
/// and after (`recordTiles`), and they join the open session: a stroke is one step, and one that also
/// moved an entity is still one.
pub fn History(comptime Scene: type) type {
    return struct {
        const Self = @This();
        const Entity = Scene.Entity;

        /// One entity's change: `null` before is a creation, `null` after a destruction.
        pub const Change = struct { uuid: EntityUuid, before: ?Entity, after: ?Entity };
        /// One tilemap's cells before and after a stroke.
        pub const TileChange = struct { map: engine.asset.TilemapHandle, before: []u16, after: []u16 };
        pub const Command = struct { changes: []Change, tiles: []TileChange };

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
        /// Strokes reported during the open session, recorded with it when it commits.
        pending_tiles: std.ArrayList(TileChange) = .empty,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            if (self.snapshot) |*snapshot| snapshot.deinit(self.allocator);
            for (self.commands.items) |command| self.free(command);
            self.commands.deinit(self.allocator);
            for (self.pending_tiles.items) |change| self.freeTiles(change);
            self.pending_tiles.deinit(self.allocator);
        }

        fn free(self: *Self, command: Command) void {
            self.allocator.free(command.changes);
            for (command.tiles) |change| self.freeTiles(change);
            self.allocator.free(command.tiles);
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
            for (self.commands.items) |command| self.free(command);
            self.commands.clearRetainingCapacity();
            for (self.pending_tiles.items) |change| self.freeTiles(change);
            self.pending_tiles.clearRetainingCapacity();
            self.done = 0;
            self.saved_at = 0;
        }

        /// Open a session over the scene as it is now. A no-op while one is open.
        pub fn begin(self: *Self, scene: *const Scene) !void {
            if (self.snapshot != null) return;
            var snapshot: std.AutoArrayHashMapUnmanaged(EntityUuid, Entity) = .empty;
            errdefer snapshot.deinit(self.allocator);
            try snapshot.ensureTotalCapacity(self.allocator, scene.count());
            for (scene.uuids()) |uuid| snapshot.putAssumeCapacity(uuid, scene.entity(uuid).?);
            self.snapshot = snapshot;
        }

        /// A brush stroke on `map`: its cells before and after, copied. Recorded with the open session
        /// when it commits.
        pub fn recordTiles(self: *Self, map: engine.asset.TilemapHandle, before: []const u16, after: []const u16) !void {
            const before_copy = try self.allocator.dupe(u16, before);
            errdefer self.allocator.free(before_copy);
            const after_copy = try self.allocator.dupe(u16, after);
            errdefer self.allocator.free(after_copy);
            try self.pending_tiles.append(self.allocator, .{ .map = map, .before = before_copy, .after = after_copy });
        }

        /// Close the open session, recording what it changed as one command — nothing, if nothing did.
        /// A no-op with no session open.
        pub fn commit(self: *Self, scene: *const Scene) !void {
            var snapshot = self.snapshot orelse return;
            defer {
                snapshot.deinit(self.allocator);
                self.snapshot = null;
            }
            var changes: std.ArrayList(Change) = .empty;
            errdefer changes.deinit(self.allocator);
            var it = snapshot.iterator();
            while (it.next()) |entry| {
                const after = scene.entity(entry.key_ptr.*);
                if (after != null and engine.entities.eql(Entity, entry.value_ptr.*, after.?)) continue;
                try changes.append(self.allocator, .{ .uuid = entry.key_ptr.*, .before = entry.value_ptr.*, .after = after });
            }
            for (scene.uuids()) |uuid| {
                if (snapshot.contains(uuid)) continue;
                try changes.append(self.allocator, .{ .uuid = uuid, .before = null, .after = scene.entity(uuid).? });
            }
            if (changes.items.len == 0 and self.pending_tiles.items.len == 0) return;
            const owned = try changes.toOwnedSlice(self.allocator);
            errdefer self.allocator.free(owned);
            const tiles = try self.pending_tiles.toOwnedSlice(self.allocator);
            try self.push(.{ .changes = owned, .tiles = tiles });
        }

        fn push(self: *Self, command: Command) !void {
            errdefer self.free(command);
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
            try self.commands.append(self.allocator, command);
            self.done += 1;
        }

        /// Take the last command back. Commits an open session first, so an edit in progress is the
        /// thing undone rather than lost.
        pub fn undo(self: *Self, scene: *Scene, tiles: *TileEdits) !void {
            try self.commit(scene);
            if (self.done == 0) return;
            const command = self.commands.items[self.done - 1];
            var index = command.changes.len;
            while (index > 0) {
                index -= 1;
                try restore(scene, command.changes[index].uuid, command.changes[index].before);
            }
            index = command.tiles.len;
            while (index > 0) {
                index -= 1;
                tiles.setCells(command.tiles[index].map, command.tiles[index].before);
            }
            self.done -= 1;
        }

        pub fn redo(self: *Self, scene: *Scene, tiles: *TileEdits) !void {
            try self.commit(scene);
            if (self.done == self.commands.items.len) return;
            const command = self.commands.items[self.done];
            for (command.changes) |change| try restore(scene, change.uuid, change.after);
            for (command.tiles) |change| tiles.setCells(change.map, change.after);
            self.done += 1;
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
        pub fn dirty(self: *const Self) bool {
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

const TestScene = engine.entities.Store(struct { health: struct { hp: u8 }, tag: engine.utils.BoundedString(8) });

fn testUuid(n: u8) EntityUuid {
    return EntityUuid.fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, n));
}

test "a deletion undone brings back the same entity, under the same uuid" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 7 }, .tag = try .fromText("crate") });
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(&scene);
    const before = scene.entity(testUuid(1)).?;
    _ = scene.destroy(testUuid(1));
    try history.commit(&scene);

    try history.undo(&scene, &tiles);
    try std.testing.expect(engine.entities.eql(TestScene.Entity, before, scene.entity(testUuid(1)).?));
    try history.redo(&scene, &tiles);
    try std.testing.expect(!scene.contains(testUuid(1)));
}

test "every change in one session is one step back" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 0 } });
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    // A drag: the value passes through three before the hand lets go.
    try history.begin(&scene);
    for ([_]u8{ 1, 2, 3 }) |hp| scene.get(testUuid(1), .health).?.hp = hp;
    try history.commit(&scene);

    try history.undo(&scene, &tiles);
    try std.testing.expectEqual(@as(u8, 0), scene.get(testUuid(1), .health).?.hp);
    try std.testing.expect(!history.canUndo());
}

test "a session that changed nothing records nothing" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .tag = try .fromText("same") });
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(&scene);
    // Rewritten with the same text and garbage past it, as a field edited twice can leave: a different
    // undefined tail, no different value. (Debug fills `undefined` with one pattern, so the tail is
    // poked by hand or the two would agree byte for byte anyway.)
    const tag = scene.get(testUuid(1), .tag).?;
    tag.* = try .fromText("same");
    tag.bytes.buffer[6] = 'z';
    try history.commit(&scene);
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.dirty());
}

test "a new edit after an undo ends the redo" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 0 } });
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    for ([_]u8{ 1, 2 }) |hp| {
        try history.begin(&scene);
        scene.get(testUuid(1), .health).?.hp = hp;
        try history.commit(&scene);
    }
    try history.undo(&scene, &tiles);
    try std.testing.expect(history.canRedo());
    try history.begin(&scene);
    try scene.put(testUuid(2), .{});
    try history.commit(&scene);
    try std.testing.expect(!history.canRedo());
}

test "undoing back to the save point makes the scene clean, and past it dirty again" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 0 } });
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = TileEdits.init(gpa, undefined);
    defer tiles.deinit();

    try history.begin(&scene);
    scene.get(testUuid(1), .health).?.hp = 1;
    try history.commit(&scene);
    history.markSaved();
    try history.begin(&scene);
    scene.get(testUuid(1), .health).?.hp = 2;
    try history.commit(&scene);
    try std.testing.expect(history.dirty());

    try history.undo(&scene, &tiles);
    try std.testing.expect(!history.dirty());
    try history.undo(&scene, &tiles);
    try std.testing.expect(history.dirty());
    try history.redo(&scene, &tiles);
    try std.testing.expect(!history.dirty());
}

test "a stroke is one step back, and forward again" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    var history = History(TestScene).init(gpa);
    defer history.deinit();
    var tiles = try TileEdits.testEdits();
    defer tiles.deinit();
    const map = TileEdits.test_handle;
    const edited = tiles.get(map).?;

    // A stroke over two frames' sessions, as the brush makes one: painted across both, recorded when
    // the button comes up.
    const before = try gpa.dupe(u16, edited.cells);
    defer gpa.free(before);
    try history.begin(&scene);
    _ = tiles.paint(map, 1, 0, 1);
    try history.commit(&scene);
    try history.begin(&scene);
    _ = tiles.paint(map, 0, 0, 0);
    try history.recordTiles(map, before, edited.cells);
    try history.commit(&scene);

    try history.undo(&scene, &tiles);
    try std.testing.expectEqualSlices(u16, &.{ 1, 0, 1 }, edited.cells);
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.dirty());
    try history.redo(&scene, &tiles);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1, 1 }, edited.cells);
    try std.testing.expect(history.dirty());
}
