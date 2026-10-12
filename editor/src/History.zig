//! Undo and redo for a scene: every change, recorded as what each touched entity was before and after.

const std = @import("std");
const engine = @import("egg-9");

const EntityUuid = engine.scene.EntityUuid;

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
pub fn History(comptime Scene: type) type {
    return struct {
        const Self = @This();
        const Entity = Scene.Entity;

        /// One entity's change: `null` before is a creation, `null` after a destruction.
        pub const Change = struct { uuid: EntityUuid, before: ?Entity, after: ?Entity };
        pub const Command = struct { changes: []Change };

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

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            if (self.snapshot) |*snapshot| snapshot.deinit(self.allocator);
            for (self.commands.items) |command| self.allocator.free(command.changes);
            self.commands.deinit(self.allocator);
        }

        /// Forget everything — a scene reloaded from disk starts a history of its own — and call that
        /// state saved.
        pub fn reset(self: *Self) void {
            if (self.snapshot) |*snapshot| snapshot.deinit(self.allocator);
            self.snapshot = null;
            for (self.commands.items) |command| self.allocator.free(command.changes);
            self.commands.clearRetainingCapacity();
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
                if (after != null and engine.scene.eql(Entity, entry.value_ptr.*, after.?)) continue;
                try changes.append(self.allocator, .{ .uuid = entry.key_ptr.*, .before = entry.value_ptr.*, .after = after });
            }
            for (scene.uuids()) |uuid| {
                if (snapshot.contains(uuid)) continue;
                try changes.append(self.allocator, .{ .uuid = uuid, .before = null, .after = scene.entity(uuid).? });
            }
            if (changes.items.len == 0) return;
            try self.push(try changes.toOwnedSlice(self.allocator));
        }

        fn push(self: *Self, changes: []Change) !void {
            errdefer self.allocator.free(changes);
            // A new command ends every redo: those states can no longer be reached.
            for (self.commands.items[self.done..]) |command| self.allocator.free(command.changes);
            self.commands.shrinkRetainingCapacity(self.done);
            if (self.saved_at) |saved| if (saved > self.done) {
                self.saved_at = null;
            };
            if (self.commands.items.len == depth) {
                self.allocator.free(self.commands.orderedRemove(0).changes);
                self.done -= 1;
                if (self.saved_at) |saved| self.saved_at = if (saved == 0) null else saved - 1;
            }
            try self.commands.append(self.allocator, .{ .changes = changes });
            self.done += 1;
        }

        /// Take the last command back. Commits an open session first, so an edit in progress is the
        /// thing undone rather than lost.
        pub fn undo(self: *Self, scene: *Scene) !void {
            try self.commit(scene);
            if (self.done == 0) return;
            const command = self.commands.items[self.done - 1];
            var index = command.changes.len;
            while (index > 0) {
                index -= 1;
                try restore(scene, command.changes[index].uuid, command.changes[index].before);
            }
            self.done -= 1;
        }

        pub fn redo(self: *Self, scene: *Scene) !void {
            try self.commit(scene);
            if (self.done == self.commands.items.len) return;
            for (self.commands.items[self.done].changes) |change| try restore(scene, change.uuid, change.after);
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

const TestScene = engine.scene.Scene(struct { health: struct { hp: u8 }, tag: engine.BoundedString(8) });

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

    try history.begin(&scene);
    const before = scene.entity(testUuid(1)).?;
    _ = scene.destroy(testUuid(1));
    try history.commit(&scene);

    try history.undo(&scene);
    try std.testing.expect(engine.scene.eql(TestScene.Entity, before, scene.entity(testUuid(1)).?));
    try history.redo(&scene);
    try std.testing.expect(!scene.contains(testUuid(1)));
}

test "every change in one session is one step back" {
    const gpa = std.testing.allocator;
    var scene = TestScene.init(gpa);
    defer scene.deinit();
    try scene.put(testUuid(1), .{ .health = .{ .hp = 0 } });
    var history = History(TestScene).init(gpa);
    defer history.deinit();

    // A drag: the value passes through three before the hand lets go.
    try history.begin(&scene);
    for ([_]u8{ 1, 2, 3 }) |hp| scene.get(testUuid(1), .health).?.hp = hp;
    try history.commit(&scene);

    try history.undo(&scene);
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

    for ([_]u8{ 1, 2 }) |hp| {
        try history.begin(&scene);
        scene.get(testUuid(1), .health).?.hp = hp;
        try history.commit(&scene);
    }
    try history.undo(&scene);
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

    try history.begin(&scene);
    scene.get(testUuid(1), .health).?.hp = 1;
    try history.commit(&scene);
    history.markSaved();
    try history.begin(&scene);
    scene.get(testUuid(1), .health).?.hp = 2;
    try history.commit(&scene);
    try std.testing.expect(history.dirty());

    try history.undo(&scene);
    try std.testing.expect(!history.dirty());
    try history.undo(&scene);
    try std.testing.expect(history.dirty());
    try history.redo(&scene);
    try std.testing.expect(!history.dirty());
}
