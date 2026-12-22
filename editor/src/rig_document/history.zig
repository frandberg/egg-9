//! Undo and redo for a rig document, by diffing (`editor/CLAUDE.md`, undo by diffing): a session
//! (`begin`, then `commit`) copies the whole rig and its editor file at its start and, at its end,
//! records the copy before and a copy after as one command — nothing when the two write the same
//! bytes. Nothing that edits the rig reports itself: the inspector, a drag in the view, a bone added,
//! and every later edit are undoable by being edits.
//!
//! **Whole copies, not entity changes.** A rig is a few kilobytes — a scene's history keys changes by
//! entity because a level is many — so a copy and a write per gesture costs nothing worth a finer
//! scheme, and a copy restores any change whole, a reparent that reorders the bones included. Compared
//! by what `asset.Rig.write` and `RigAuthoring.write` make of them, so a change is exactly a change to
//! a file the document saves.
//!
//! "Unsaved" is a position in the history (`isDirty`), as a scene's is.

const std = @import("std");
const engine = @import("egg-9");
const RigAuthoring = @import("RigAuthoring.zig");

const Rig = engine.asset.Rig;

const History = @This();

/// A rig and its editor file at one moment, owning everything they hold, and the bytes they write.
pub const Snapshot = struct {
    arena: std.heap.ArenaAllocator,
    rig: Rig,
    authoring: RigAuthoring.Data,
    bytes: []const u8,

    /// A copy of `rig` and `authoring` on the heap of `allocator`.
    pub fn take(allocator: std.mem.Allocator, rig: Rig, authoring: RigAuthoring.Data) std.mem.Allocator.Error!*Snapshot {
        const snapshot = try allocator.create(Snapshot);
        errdefer allocator.destroy(snapshot);
        snapshot.arena = .init(allocator);
        errdefer snapshot.arena.deinit();
        const arena = snapshot.arena.allocator();
        snapshot.rig = try rig.clone(arena);
        snapshot.authoring = try RigAuthoring.clone(authoring, arena);
        snapshot.bytes = try writeBytes(arena, rig, authoring);
        return snapshot;
    }

    pub fn destroy(self: *Snapshot, allocator: std.mem.Allocator) void {
        self.arena.deinit();
        allocator.destroy(self);
    }
};

/// What `rig` and `authoring` save as, one after the other, in `allocator`.
pub fn writeBytes(allocator: std.mem.Allocator, rig: Rig, authoring: RigAuthoring.Data) std.mem.Allocator.Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    // Written into memory: a write that fails is out of memory.
    rig.write(&out.writer) catch return error.OutOfMemory;
    RigAuthoring.write(authoring, &out.writer) catch return error.OutOfMemory;
    return out.toOwnedSlice() catch error.OutOfMemory;
}

pub const Command = struct { before: *Snapshot, after: *Snapshot };

/// The oldest commands are dropped past this many.
pub const depth = 256;

allocator: std.mem.Allocator,
commands: std.ArrayList(Command) = .empty,
/// `commands[0..done]` are applied; the rest are what `redo` brings back.
done: usize = 0,
/// `done` when the rig was last saved, or `null` once that state has left the history.
saved_at: ?usize = 0,
/// The rig as it was when the open session began; `null` when none is open.
open: ?*Snapshot = null,

pub fn init(allocator: std.mem.Allocator) History {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *History) void {
    self.reset();
    self.commands.deinit(self.allocator);
}

/// Forget everything — a rig read again starts a history of its own — and call that state saved.
pub fn reset(self: *History) void {
    if (self.open) |snapshot| snapshot.destroy(self.allocator);
    self.open = null;
    for (self.commands.items) |command| self.free(command);
    self.commands.clearRetainingCapacity();
    self.done = 0;
    self.saved_at = 0;
}

fn free(self: *History, command: Command) void {
    command.before.destroy(self.allocator);
    command.after.destroy(self.allocator);
}

/// Open a session over the rig as it is now. A no-op while one is open.
pub fn begin(self: *History, rig: Rig, authoring: RigAuthoring.Data) std.mem.Allocator.Error!void {
    if (self.open != null) return;
    self.open = try Snapshot.take(self.allocator, rig, authoring);
}

/// Close the open session, recording what changed as one command — nothing, if nothing did. The
/// copy after, when one was recorded, which the document may take its rig from; `null` otherwise. A
/// no-op with no session open.
pub fn commit(self: *History, rig: Rig, authoring: RigAuthoring.Data) std.mem.Allocator.Error!?*const Snapshot {
    const before = self.open orelse return null;
    {
        var scratch: std.heap.ArenaAllocator = .init(self.allocator);
        defer scratch.deinit();
        const now = try writeBytes(scratch.allocator(), rig, authoring);
        if (std.mem.eql(u8, now, before.bytes)) {
            before.destroy(self.allocator);
            self.open = null;
            return null;
        }
    }
    const after = try Snapshot.take(self.allocator, rig, authoring);
    errdefer after.destroy(self.allocator);
    try self.commands.ensureUnusedCapacity(self.allocator, 1);
    // Redo's future is replaced, and the save point with it if it was there.
    for (self.commands.items[self.done..]) |command| self.free(command);
    self.commands.shrinkRetainingCapacity(self.done);
    if (self.saved_at) |at| if (at > self.done) {
        self.saved_at = null;
    };
    self.commands.appendAssumeCapacity(.{ .before = before, .after = after });
    self.open = null;
    self.done += 1;
    if (self.commands.items.len > depth) {
        self.free(self.commands.orderedRemove(0));
        self.done -= 1;
        self.saved_at = if (self.saved_at) |at| if (at > 0) at - 1 else null else null;
    }
    return after;
}

pub fn canUndo(self: *const History) bool {
    return self.done > 0;
}

pub fn canRedo(self: *const History) bool {
    return self.done < self.commands.items.len;
}

/// The rig to go back to, one command back, or `null` with nothing to undo. Commit the open session
/// first.
pub fn undo(self: *History) ?*const Snapshot {
    std.debug.assert(self.open == null);
    if (!self.canUndo()) return null;
    self.done -= 1;
    return self.commands.items[self.done].before;
}

/// The rig to go forward to, or `null` with nothing to redo.
pub fn redo(self: *History) ?*const Snapshot {
    std.debug.assert(self.open == null);
    if (!self.canRedo()) return null;
    self.done += 1;
    return self.commands.items[self.done - 1].after;
}

/// Whether the rig differs from what was last saved.
pub fn isDirty(self: *const History) bool {
    return self.saved_at != self.done;
}

/// The rig as it is now is what was saved.
pub fn markSaved(self: *History) void {
    self.saved_at = self.done;
}

test "a session that changes nothing records nothing, one that does is undone and redone whole, and unsaved is a place in the history" {
    const allocator = std.testing.allocator;
    var history: History = .init(allocator);
    defer history.deinit();
    var bones = [_]Rig.Bone{ .{ .name = "root" }, .{ .name = "arm", .parent = "root", .length = 10 } };
    const rig: Rig = .{ .bones = &bones };
    try history.begin(rig, .{});
    try std.testing.expectEqual(@as(?*const Snapshot, null), try history.commit(rig, .{}));
    try std.testing.expect(!history.canUndo());
    try std.testing.expect(!history.isDirty());

    try history.begin(rig, .{});
    bones[1].length = 20;
    const after = (try history.commit(rig, .{})).?;
    try std.testing.expectEqual(@as(f32, 20), after.rig.bones[1].length);
    try std.testing.expect(history.isDirty());
    const back = history.undo().?;
    try std.testing.expectEqual(@as(f32, 10), back.rig.bones[1].length);
    try std.testing.expect(!history.isDirty());
    const forward = history.redo().?;
    try std.testing.expectEqual(@as(f32, 20), forward.rig.bones[1].length);
    history.markSaved();
    try std.testing.expect(!history.isDirty());
    // An edit to the editor file alone is an edit too.
    try history.begin(rig, .{});
    _ = (try history.commit(rig, .{ .link_sides = false })).?;
    try std.testing.expect(history.isDirty());
}

test "a session fails each allocation cleanly, recording a whole command or none" {
    var bones = [_]Rig.Bone{ .{ .name = "root" }, .{ .name = "arm", .parent = "root", .length = 10 } };
    const rig: Rig = .{ .bones = &bones };
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
        var history: History = .init(failing.allocator());
        defer history.deinit();
        bones[1].length = 10;
        const recorded = record: {
            history.begin(rig, .{}) catch |err| {
                try std.testing.expectEqual(error.OutOfMemory, err);
                break :record false;
            };
            bones[1].length = 30;
            _ = history.commit(rig, .{}) catch |err| {
                try std.testing.expectEqual(error.OutOfMemory, err);
                break :record false;
            };
            break :record true;
        };
        try std.testing.expectEqual(recorded, history.canUndo());
        if (!failing.has_induced_failure) break;
    }
}
