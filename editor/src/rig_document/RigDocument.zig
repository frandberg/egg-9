//! A rig opened to edit (`editor/CLAUDE.md`, the rig document): its file as the engine reads it
//! (`asset.Rig`), what the editor keeps beside it (`RigAuthoring`), the bone selected, whether it is
//! built at rest or posed, its history, and what changes it — a bone added, removed, renamed,
//! reparented, moved, turned and stretched, a shape on it, a slot's place in the draw order, a test pose
//! — saved back to its source file in the engine's own form (`asset.Rig.write`).
//!
//! **The rig as the engine reads it, edited in place.** Every slice it holds is in the document's arena
//! — read, or copied there by the history — so a widget writes a bone's number straight into it and the
//! view draws it the frame it is made. A list that grows or shrinks is a new slice in the arena; the
//! garbage that leaves is dropped at the next commit, which takes the rig from the history's copy.
//!
//! **Autosaved**: two seconds after the last change a rig the engine would read is written to its file,
//! so a crash loses at most that. One the engine would refuse is not, and the status says why.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const utils = @import("utils");
const History = @import("history.zig");
const RigAuthoring = @import("RigAuthoring.zig");
const angles = @import("angles.zig");
const sides = @import("sides.zig");
const Status = @import("../ui/Status.zig");

const math = engine.math;
const Rig = asset.Rig;
const log = std.log.scoped(.editor);

const RigDocument = @This();

/// Whether the rig is built at rest — what every clip is relative to — or seen in a test pose.
pub const Mode = enum { build, pose };

/// How long after the last change the rig is written to its file, in seconds.
pub const autosave_delay: f32 = 2;

allocator: std.mem.Allocator,
io: std.Io,
status: *Status,
/// The rig's source file.
path: [:0]u8,
/// The rig as the registry names it.
handle: asset.RigHandle,
/// Holds every slice of `rig` and `authoring`.
arena: std.heap.ArenaAllocator,
rig: Rig,
authoring: RigAuthoring.Data,
history: History,
/// The bone selected, an index into `rig.bones`.
selected: ?usize = null,
mode: Mode = .build,
/// The selected bone as the last frame left it, so an edit to it shows as a difference
/// (`followEdits`).
followed: ?Followed = null,
/// Seconds the rig has had a change no save holds, counted toward an autosave; `null` once a save was
/// tried for it.
unsaved_for: ?f32 = null,
/// Bumped whenever the bones may be replaced, reordered or fewer — read, restored, added, removed,
/// reparented — so whatever holds an index into them (a drag in the view) knows it may be stale.
revision: u64 = 0,
/// Why the editor file could not be read, while it could not: it is then never written over, so what it
/// held is not lost to an autosave, until the user chooses to (`overwriteAuthoring`).
authoring_refused: ?anyerror = null,
/// The rig file as last read or written, hashed: a file that differs was changed on disk by something
/// else (`checkDisk`).
rig_seen: u64 = 0,
/// The editor file as last read or written, hashed; `null` while there is none.
authoring_seen: ?u64 = null,
/// A file changed on disk while the rig had changes no save holds: saving waits for the answer —
/// `reloadFromDisk` or `keepMine`.
changed_on_disk: bool = false,
/// Seconds since the files were last looked at for a change on disk.
since_checked: f32 = 0,

/// What of a bone the rig document keeps in step elsewhere: its place, turn and length, and its shape.
pub const Followed = struct {
    /// The bone, and the document's revision when it was read: a revision moved is another bone.
    bone: usize,
    revision: u64,
    x: f32,
    y: f32,
    rotation: f32,
    length: f32,
    shape: ?Rig.Shape,
    color: utils.BoundedString(9) = .{},

    fn read(document: *const RigDocument, index: usize) Followed {
        const bone = document.rig.bones[index];
        var followed: Followed = .{ .bone = index, .revision = document.revision, .x = bone.x, .y = bone.y, .rotation = bone.rotation, .length = bone.length, .shape = null };
        if (document.findShape(index)) |shape| {
            followed.shape = shape.*;
            // A color the format reads is at most `#rrggbbaa`.
            followed.color.set(shape.color) catch unreachable;
        }
        return followed;
    }

    /// Whether `a` and `b` are the same bone with the same place, turn, length and shape.
    fn isSame(a: Followed, b: Followed) bool {
        if (a.bone != b.bone or a.revision != b.revision) return false;
        if (a.x != b.x or a.y != b.y or a.rotation != b.rotation or a.length != b.length) return false;
        if ((a.shape == null) != (b.shape == null)) return false;
        const x = a.shape orelse return true;
        const y = b.shape.?;
        return x.kind == y.kind and x.length == y.length and std.meta.eql(x.widths, y.widths) and std.meta.eql(x.overlaps, y.overlaps) and std.meta.eql(x.roundness, y.roundness) and std.mem.eql(u8, a.color.text(), b.color.text());
    }
};

/// What `init` fails with: the file read and parsed as a rig, and out of memory.
pub const InitError = std.Io.Dir.ReadFileAllocError || Rig.ParseError;

/// The rig at `path`, the registry's `handle`, opened: its editor file beside it read too — nothing,
/// with a warning, for one that cannot be read. `status` is the application's.
pub fn init(self: *RigDocument, allocator: std.mem.Allocator, io: std.Io, status: *Status, path: []const u8, handle: asset.RigHandle) InitError!void {
    const owned_path = try allocator.dupeSentinel(u8, path, 0);
    errdefer allocator.free(owned_path);
    self.* = .{
        .allocator = allocator,
        .io = io,
        .status = status,
        .path = owned_path,
        .handle = handle,
        .arena = .init(allocator),
        .rig = undefined,
        .authoring = .{},
        .history = .init(allocator),
    };
    errdefer self.arena.deinit();
    try self.read();
}

pub fn deinit(self: *RigDocument) void {
    self.history.deinit();
    self.arena.deinit();
    self.allocator.free(self.path);
}

/// The rig's file and its editor file read into the arena, in place of what it held.
fn read(self: *RigDocument) InitError!void {
    var fresh: std.heap.ArenaAllocator = .init(self.allocator);
    errdefer fresh.deinit();
    const arena = fresh.allocator();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, self.path, arena, .limited(asset.max_source_bytes));
    const rig = try Rig.parse(arena, bytes);
    const authoring = try self.readAuthoring(arena);
    self.arena.deinit();
    self.arena = fresh;
    self.rig = rig;
    self.authoring = authoring.data;
    self.authoring_refused = authoring.refused;
    self.authoring_seen = authoring.seen;
    self.rig_seen = std.hash.Wyhash.hash(0, bytes);
    self.changed_on_disk = false;
    self.revision += 1;
    self.selected = if (self.selected) |index| if (index < rig.bones.len) index else null else null;
    self.followed = null;
}

/// The editor file as read: its data, what of it was seen, and why it could not be read — its data
/// then the defaults, and the file left as it is.
const ReadAuthoring = struct { data: RigAuthoring.Data = .{}, seen: ?u64 = null, refused: ?anyerror = null };

fn readAuthoring(self: *RigDocument, arena: std.mem.Allocator) std.mem.Allocator.Error!ReadAuthoring {
    const path = try RigAuthoring.findPath(arena, self.path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, path, arena, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.FileNotFound => return .{},
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: cannot read it ({t}); its poses and references are not shown, and it is not written over", .{ path, err });
            return .{ .refused = err };
        },
    };
    const seen = std.hash.Wyhash.hash(0, bytes);
    const data = RigAuthoring.parse(arena, bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: {t}; its poses and references are not shown, and it is not written over", .{ path, err });
            return .{ .seen = seen, .refused = err };
        },
    };
    return .{ .data = data, .seen = seen };
}

/// The file at `path` hashed; `null` when there is none, and `otherwise` when it cannot be read — no
/// change can be told then.
fn hashFile(self: *const RigDocument, path: []const u8, otherwise: ?u64) std.mem.Allocator.Error!?u64 {
    const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.FileNotFound => return null,
        error.OutOfMemory => |e| return e,
        else => return otherwise,
    };
    defer self.allocator.free(bytes);
    return std.hash.Wyhash.hash(0, bytes);
}

/// Whether the rig file or its editor file differs from what was last read or written: something else
/// changed it on disk.
pub fn checkDisk(self: *const RigDocument) std.mem.Allocator.Error!bool {
    if (try self.hashFile(self.path, self.rig_seen) != self.rig_seen) return true;
    const editor_path = try RigAuthoring.findPath(self.allocator, self.path);
    defer self.allocator.free(editor_path);
    return try self.hashFile(editor_path, self.authoring_seen) != self.authoring_seen;
}

/// The rig's name, as its file is called.
pub fn findName(self: *const RigDocument) []const u8 {
    const base = std.fs.path.basename(self.path);
    return if (std.mem.endsWith(u8, base, ".json")) base[0 .. base.len - ".json".len] else base;
}

// ---------------------------------------------------------------------------------------------------
// The history, saving and reading again.

/// Open the frame's session: every edit until no widget and no drag is held is one step back.
pub fn beginEdit(self: *RigDocument) std.mem.Allocator.Error!void {
    try self.history.begin(self.rig, self.authoring);
}

/// Close the session, recording what changed; the rig is then taken from the history's copy, which
/// drops what the edits left in the arena.
pub fn commitEdit(self: *RigDocument) std.mem.Allocator.Error!void {
    const after = try self.history.commit(self.rig, self.authoring) orelse return;
    try self.restore(after);
    self.unsaved_for = 0;
}

/// `snapshot`'s rig and editor file made the document's, copied into a fresh arena.
fn restore(self: *RigDocument, snapshot: *const History.Snapshot) std.mem.Allocator.Error!void {
    var fresh: std.heap.ArenaAllocator = .init(self.allocator);
    errdefer fresh.deinit();
    const rig = try snapshot.rig.clone(fresh.allocator());
    const authoring = try RigAuthoring.clone(snapshot.authoring, fresh.allocator());
    self.arena.deinit();
    self.arena = fresh;
    self.rig = rig;
    self.authoring = authoring;
    if (self.selected) |index| if (index >= rig.bones.len) {
        self.selected = null;
    };
    self.followed = null;
    self.revision += 1;
}

pub fn undo(self: *RigDocument) std.mem.Allocator.Error!void {
    try self.commitEdit();
    const snapshot = self.history.undo() orelse return;
    try self.restore(snapshot);
    self.unsaved_for = 0;
}

pub fn redo(self: *RigDocument) std.mem.Allocator.Error!void {
    try self.commitEdit();
    const snapshot = self.history.redo() orelse return;
    try self.restore(snapshot);
    self.unsaved_for = 0;
}

pub fn isDirty(self: *const RigDocument) bool {
    return self.history.isDirty();
}

/// The rig to its file, in the engine's form, and its editor file beside it — refused, its file left
/// as it was, when the engine would refuse to read it, the reason by name in the status. Whether it
/// was saved.
pub fn save(self: *RigDocument) std.mem.Allocator.Error!bool {
    return self.write(false, false);
}

fn write(self: *RigDocument, quiet: bool, overwrite: bool) std.mem.Allocator.Error!bool {
    // An edit still in progress is part of what is saved, and of the save point.
    try self.commitEdit();
    self.unsaved_for = null;
    self.rig.validate() catch |err| {
        self.status.set("{s} is not saved: the engine refuses it ({t})", .{ self.findName(), err });
        return false;
    };
    // Something else changed a file since it was read: neither is written over without the answer.
    if (!overwrite and (self.changed_on_disk or try self.checkDisk())) {
        self.changed_on_disk = true;
        self.status.set("{s} is not saved: its file changed on disk since it was read; in the Rig tab, reload it or keep these changes", .{self.findName()});
        return false;
    }
    var out: std.Io.Writer.Allocating = .init(self.allocator);
    defer out.deinit();
    // Written into memory: a write that fails is out of memory.
    self.rig.write(&out.writer) catch return error.OutOfMemory;
    utils.file.writeAtomically(self.io, self.path, out.written()) catch |err| {
        self.status.set("save failed: {s}: {t}", .{ std.fs.path.basename(self.path), err });
        return false;
    };
    self.rig_seen = std.hash.Wyhash.hash(0, out.written());
    // Written once it holds anything, or once it has a file, and never made empty — nor written over
    // while it could not be read.
    const editor_path = try RigAuthoring.findPath(self.allocator, self.path);
    defer self.allocator.free(editor_path);
    if (self.authoring_refused == null and (self.authoring_seen != null or !RigAuthoring.isEmpty(self.authoring))) {
        out.clearRetainingCapacity();
        RigAuthoring.write(self.authoring, &out.writer) catch return error.OutOfMemory;
        utils.file.writeAtomically(self.io, editor_path, out.written()) catch |err| {
            self.status.set("save failed: {s}: {t}", .{ std.fs.path.basename(editor_path), err });
            return false;
        };
        self.authoring_seen = std.hash.Wyhash.hash(0, out.written());
    }
    self.history.markSaved();
    if (self.authoring_refused) |err| {
        self.status.set("{s} {s}; {s} could not be read ({t}) and is left as it is: fix it and Revert, or write over it from the Rig tab", .{ if (quiet) "autosaved" else "saved", self.findName(), std.fs.path.basename(editor_path), err });
    } else if (quiet) self.status.set("autosaved {s}", .{self.findName()}) else self.status.set("saved {s}", .{self.findName()});
    return true;
}

/// Seconds passed between frames, while no gesture is open: once a second the files are looked at —
/// one changed on disk is read again at once while the rig has no unsaved change, and otherwise holds
/// every save until it is answered (`changed_on_disk`); and the rig is written to its file once it has
/// had a change no save holds for `autosave_delay`. One the engine would refuse is tried once, and
/// again after the next change.
pub fn tick(self: *RigDocument, seconds: f32) std.mem.Allocator.Error!void {
    if (self.history.open != null) return;
    self.since_checked += seconds;
    if (self.since_checked >= 1 and !self.changed_on_disk) {
        self.since_checked = 0;
        if (try self.checkDisk()) {
            if (!self.isDirty()) {
                try self.reloadFromDisk();
                self.status.set("{s} changed on disk; read again", .{self.findName()});
                return;
            }
            self.changed_on_disk = true;
            self.status.set("{s} changed on disk while it has unsaved changes: reload it, or keep these changes, in the Rig tab", .{self.findName()});
        }
    }
    if (self.changed_on_disk) return;
    const counted = self.unsaved_for orelse return;
    if (!self.history.isDirty()) return;
    self.unsaved_for = counted + seconds;
    if (self.unsaved_for.? >= autosave_delay) _ = try self.write(true, false);
}

/// The answer to a file changed on disk: the rig read from it again, these changes dropped.
pub fn reloadFromDisk(self: *RigDocument) std.mem.Allocator.Error!void {
    try self.revert();
}

/// The answer to a file changed on disk: these changes written over it.
pub fn keepMine(self: *RigDocument) std.mem.Allocator.Error!bool {
    self.changed_on_disk = false;
    return self.write(false, true);
}

/// The editor file that could not be read written over at the next save, what the editor holds of
/// it — the defaults, and what was made since — taking its place: the user's choice.
pub fn overwriteAuthoring(self: *RigDocument) std.mem.Allocator.Error!bool {
    self.authoring_refused = null;
    return self.write(false, false);
}

/// The rig read from its file again, its history begun anew.
pub fn revert(self: *RigDocument) std.mem.Allocator.Error!void {
    self.history.reset();
    self.read() catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return self.status.set("cannot read {s}: {t}", .{ std.fs.path.basename(self.path), err }),
    };
    self.unsaved_for = null;
    self.since_checked = 0;
    self.status.set("reverted {s}", .{self.findName()});
}

// ---------------------------------------------------------------------------------------------------
// Reading the rig.

/// The bones, writable: they are the arena's.
pub fn bones(self: *RigDocument) []Rig.Bone {
    return @constCast(self.rig.bones);
}

fn slots(self: *RigDocument) []Rig.Slot {
    return @constCast(self.rig.slots);
}

fn attachments(self: *RigDocument) []Rig.Attachment {
    return @constCast(self.rig.attachments);
}

/// `bone`'s parent, an index, or `null` for a root.
pub fn findParent(self: *const RigDocument, bone: usize) ?usize {
    const name = self.rig.bones[bone].parent orelse return null;
    return self.rig.findBone(name);
}

/// Whether `bone` is `above` or under it.
pub fn isUnder(self: *const RigDocument, bone: usize, above: usize) bool {
    var at: ?usize = bone;
    while (at) |index| : (at = self.findParent(index)) {
        if (index == above) return true;
    }
    return false;
}

/// Each bone's world matrix at rest, into `worlds`, one per bone.
pub fn computeRestWorlds(self: *const RigDocument, worlds: []math.Mat4f) void {
    angles.computeRestWorlds(self.rig, worlds);
}

/// The rest worlds, in `allocator`.
fn restWorlds(self: *const RigDocument, allocator: std.mem.Allocator) std.mem.Allocator.Error![]math.Mat4f {
    const worlds = try allocator.alloc(math.Mat4f, self.rig.bones.len);
    self.computeRestWorlds(worlds);
    return worlds;
}

/// The first slot on `bone`, its index.
pub fn findSlot(self: *const RigDocument, bone: usize) ?usize {
    const name = self.rig.bones[bone].name;
    for (self.rig.slots, 0..) |slot, index| if (std.mem.eql(u8, slot.bone, name)) return index;
    return null;
}

/// The shape the first slot on `bone` shows, writable, or `null` for a bone showing no shape.
pub fn findShape(self: *const RigDocument, bone: usize) ?*Rig.Shape {
    const slot = self.findSlot(bone) orelse return null;
    const name = self.rig.slots[slot].attachment orelse return null;
    const index = self.rig.findAttachment(name) orelse return null;
    const all: []Rig.Attachment = @constCast(self.rig.attachments);
    if (all[index].shape) |*shape| return shape;
    return null;
}

/// The group entry drawing slot `slot`, writable, if a group holds it: what a far limb's tone is on.
pub fn findGroupSlot(self: *const RigDocument, slot: usize) ?*Rig.GroupSlot {
    const name = self.rig.slots[slot].name;
    for (self.rig.groups) |group| {
        const entries: []Rig.GroupSlot = @constCast(group.slots);
        for (entries) |*entry| if (std.mem.eql(u8, entry.slot, name)) return entry;
    }
    return null;
}

/// The ik constraint whose chain ends at `bone`, its index: what dragging that bone in a pose reaches
/// with.
pub fn findReachingConstraint(self: *const RigDocument, bone: usize) ?usize {
    const name = self.rig.bones[bone].name;
    for (self.rig.constraints, 0..) |constraint, index| {
        const ik = constraint.ik orelse continue;
        if (ik.bones.len > 0 and std.mem.eql(u8, ik.bones[ik.bones.len - 1], name)) return index;
    }
    return null;
}

// ---------------------------------------------------------------------------------------------------
// Bones.

fn dupe(self: *RigDocument, text: []const u8) std.mem.Allocator.Error![]const u8 {
    return self.arena.allocator().dupe(u8, text);
}

/// A name none of the rig's bones, slots or parts has: `stem`, or `stem_2`, `stem_3`…, in the arena.
fn findFreeName(self: *RigDocument, stem: []const u8) std.mem.Allocator.Error![]const u8 {
    const arena = self.arena.allocator();
    var number: usize = 1;
    while (true) : (number += 1) {
        const name = if (number == 1) try arena.dupe(u8, stem) else try std.fmt.allocPrint(arena, "{s}_{d}", .{ stem, number });
        if (self.rig.findBone(name) == null and self.rig.findSlot(name) == null and self.rig.findAttachment(name) == null) return name;
    }
}

/// Whether `bone`, an index taken at `revision`, still names the bone it did: no bone was replaced,
/// reordered or removed since. What a drag holding an index across frames asks.
pub fn isBoneLive(self: *const RigDocument, bone: usize, revision: u64) bool {
    return revision == self.revision and bone < self.rig.bones.len;
}

/// Whether `constraint`, an index taken at `revision`, still names the constraint it did.
pub fn isConstraintLive(self: *const RigDocument, constraint: usize, revision: u64) bool {
    return revision == self.revision and constraint < self.rig.constraints.len;
}

/// What an edit is refused with when it would leave a rig the engine would refuse — each with why in
/// the status line, the rig as it was.
pub const RefusedError = error{RigWouldBeRefused};

/// `before` and `before_authoring` put back, and the edit `what` refused, when the rig as edited is
/// one the engine would refuse and `before` was not: an edit never leaves a rig that cannot be saved
/// without saying so at the edit, rather than at the next save.
fn refuseUnreadable(self: *RigDocument, before: Rig, before_authoring: RigAuthoring.Data, what: []const u8) RefusedError!void {
    before.validate() catch return;
    self.rig.validate() catch |err| {
        self.rig = before;
        self.authoring = before_authoring;
        self.revision += 1;
        self.followed = null;
        self.status.set("{s} refused: the engine would refuse the rig after it ({t})", .{ what, err });
        return error.RigWouldBeRefused;
    };
}

/// A bone under `parent` — at its end — or at the root, with a capsule along it in a slot of its own,
/// drawn in front of the rest: selected, and its index.
pub fn addBone(self: *RigDocument, parent: ?usize) std.mem.Allocator.Error!usize {
    const arena = self.arena.allocator();
    const name = try self.findFreeName("bone");
    const length: f32 = 20;
    const bone: Rig.Bone = .{
        .name = name,
        .parent = if (parent) |above| self.rig.bones[above].name else null,
        .x = if (parent) |above| self.rig.bones[above].length else 0,
        .length = length,
    };
    // Every list made before any is set, so running out of memory adds nothing.
    const new_bones = try std.mem.concat(arena, Rig.Bone, &.{ self.rig.bones, &.{bone} });
    const new_attachments = try std.mem.concat(arena, Rig.Attachment, &.{ self.rig.attachments, &.{.{ .name = name, .shape = .{ .length = length, .widths = .{ 8, 8 }, .color = "#c0c0c0" } }} });
    const new_slots = try std.mem.concat(arena, Rig.Slot, &.{ self.rig.slots, &.{.{ .name = name, .bone = name, .attachment = name }} });
    self.rig.bones = new_bones;
    self.rig.attachments = new_attachments;
    self.rig.slots = new_slots;
    self.revision += 1;
    self.selected = self.rig.bones.len - 1;
    self.followed = null;
    return self.rig.bones.len - 1;
}

/// What `removeBone` refuses, with why in the status line: the last root, which a rig needs; a bone
/// a mesh kept by the rig is weighted to or laid out on, which the mesh would then name and the engine
/// refuse — the mesh's to change first; and a removal that would leave a rig the engine refuses.
pub const RemoveError = std.mem.Allocator.Error || RefusedError || error{ BoneLastRoot, BoneInMesh };

/// `bone` and every bone under it removed, with the slots on them, the parts only those slots show,
/// the constraints moving or reaching for them, their places in groups and masks — a group or a mask
/// left empty going too — and their turns and reaches in every test pose.
pub fn removeBone(self: *RigDocument, bone: usize) RemoveError!void {
    const arena = self.arena.allocator();
    var roots: usize = 0;
    for (self.rig.bones) |each| {
        if (each.parent == null) roots += 1;
    }
    if (self.rig.bones[bone].parent == null and roots == 1) {
        self.status.set("a rig needs a bone: the last root stays", .{});
        return error.BoneLastRoot;
    }
    const removed = try arena.alloc(bool, self.rig.bones.len);
    for (removed, 0..) |*gone, index| gone.* = self.isUnder(index, bone);
    const count = std.mem.count(bool, removed, &.{true});
    const isGone = struct {
        fn check(document: *const RigDocument, gone: []const bool, name: []const u8) bool {
            const index = document.rig.findBone(name) orelse return false;
            return gone[index];
        }
    }.check;

    var kept_bones: std.ArrayList(Rig.Bone) = .empty;
    for (self.rig.bones, removed) |each, gone| if (!gone) try kept_bones.append(arena, each);

    var kept_slots: std.ArrayList(Rig.Slot) = .empty;
    var gone_slots: std.ArrayList([]const u8) = .empty;
    for (self.rig.slots) |slot| {
        if (isGone(self, removed, slot.bone)) try gone_slots.append(arena, slot.name) else try kept_slots.append(arena, slot);
    }
    var kept_attachments: std.ArrayList(Rig.Attachment) = .empty;
    for (self.rig.attachments) |attachment| {
        const shown_by_gone = for (self.rig.slots) |slot| {
            if (isGone(self, removed, slot.bone) and slot.attachment != null and std.mem.eql(u8, slot.attachment.?, attachment.name)) break true;
        } else false;
        const shown_by_kept = for (kept_slots.items) |slot| {
            if (slot.attachment != null and std.mem.eql(u8, slot.attachment.?, attachment.name)) break true;
        } else false;
        if (!shown_by_gone or shown_by_kept) try kept_attachments.append(arena, attachment);
    }
    // A mesh the rig keeps naming a bone that goes is refused by name: its weights are art, which
    // dropping a bone from them would change without anyone choosing how.
    for (kept_attachments.items) |attachment| {
        const mesh = attachment.mesh orelse continue;
        const named: ?[]const u8 = named: {
            if (mesh.bone) |on| if (isGone(self, removed, on)) break :named on;
            if (mesh.skin) |skin| for (skin.bones) |each| if (isGone(self, removed, each)) break :named each;
            if (mesh.weights) |weights| for (weights) |vertex| for (vertex) |weight| if (isGone(self, removed, weight.bone)) break :named weight.bone;
            break :named null;
        };
        if (named) |name| {
            self.status.set("{s} is not removed: the mesh of the part {s} is weighted to {s}; change the mesh first", .{ self.rig.bones[bone].name, attachment.name, name });
            return error.BoneInMesh;
        }
    }
    var kept_constraints: std.ArrayList(Rig.Constraint) = .empty;
    var gone_constraints: std.ArrayList([]const u8) = .empty;
    for (self.rig.constraints) |constraint| {
        const touches = if (constraint.transform) |transform|
            isGone(self, removed, transform.bone) or isGone(self, removed, transform.target)
        else touches: {
            const ik = constraint.ik.?;
            for (ik.bones) |name| if (isGone(self, removed, name)) break :touches true;
            break :touches if (ik.target) |target| isGone(self, removed, target) else false;
        };
        if (touches) try gone_constraints.append(arena, constraint.name) else try kept_constraints.append(arena, constraint);
    }
    var kept_groups: std.ArrayList(Rig.Group) = .empty;
    for (self.rig.groups) |group| {
        var entries: std.ArrayList(Rig.GroupSlot) = .empty;
        for (group.slots) |entry| {
            const slot_gone = for (gone_slots.items) |name| {
                if (std.mem.eql(u8, name, entry.slot)) break true;
            } else false;
            if (slot_gone) continue;
            var copy = entry;
            if (copy.tone_gradient) |gradient| if (isGone(self, removed, gradient.bone)) {
                copy.tone_gradient = null;
            };
            if (copy.edge_fade) |fade| if (isGone(self, removed, fade.bone)) {
                copy.edge_fade = null;
            };
            try entries.append(arena, copy);
        }
        if (entries.items.len == 0) continue;
        var copy = group;
        copy.slots = entries.items;
        try kept_groups.append(arena, copy);
    }
    var kept_masks: std.ArrayList(Rig.Mask) = .empty;
    for (self.rig.masks) |mask| {
        var entries: std.ArrayList(Rig.MaskBone) = .empty;
        for (mask.bones) |entry| if (!isGone(self, removed, entry.bone)) try entries.append(arena, entry);
        if (entries.items.len == 0) continue;
        var copy = mask;
        copy.bones = entries.items;
        try kept_masks.append(arena, copy);
    }
    // The test poses keep nothing of what goes: a bone made later under an old name would take it.
    const Cleaned = struct {
        fn pose(document: *const RigDocument, gone: []const bool, constraints: []const []const u8, allocator: std.mem.Allocator, held: RigAuthoring.Pose) std.mem.Allocator.Error!RigAuthoring.Pose {
            var turns: std.ArrayList(RigAuthoring.Turn) = .empty;
            for (held.turns) |turn| if (!isGone(document, gone, turn.bone)) try turns.append(allocator, turn);
            var reaches: std.ArrayList(RigAuthoring.Reach) = .empty;
            for (held.reaches) |reach| {
                const dropped = for (constraints) |name| {
                    if (std.mem.eql(u8, name, reach.constraint)) break true;
                } else false;
                if (!dropped) try reaches.append(allocator, reach);
            }
            return .{ .root = held.root, .turns = turns.items, .reaches = reaches.items };
        }
    };
    var authoring = self.authoring;
    authoring.pose = try Cleaned.pose(self, removed, gone_constraints.items, arena, self.authoring.pose);
    const poses = try arena.alloc(RigAuthoring.NamedPose, self.authoring.poses.len);
    for (poses, self.authoring.poses) |*cleaned, held| cleaned.* = .{ .name = held.name, .pose = try Cleaned.pose(self, removed, gone_constraints.items, arena, held.pose) };
    authoring.poses = poses;

    const name = self.rig.bones[bone].name;
    const before = self.rig;
    const before_authoring = self.authoring;
    self.rig.bones = kept_bones.items;
    self.rig.slots = kept_slots.items;
    self.rig.attachments = kept_attachments.items;
    self.rig.constraints = kept_constraints.items;
    self.rig.groups = kept_groups.items;
    self.rig.masks = kept_masks.items;
    self.authoring = authoring;
    self.revision += 1;
    self.selected = null;
    self.followed = null;
    try self.refuseUnreadable(before, before_authoring, "removing the bone");
    if (count > 1) self.status.set("removed {s} and {d} {s} under it", .{ name, count - 1, Status.pluralize(count - 1, "bone", "bones") }) else self.status.set("removed {s}", .{name});
}

/// What `rename` refuses: an empty name, and one a bone already has.
pub const RenameError = std.mem.Allocator.Error || error{ BoneNameEmpty, BoneNameTaken, BoneNameNotUtf8 };

/// `bone` renamed `name`, and everything naming it with it — its children, the slots on it, the
/// constraints, groups, masks and meshes naming it — and the slot and the part named as it was, while
/// the name is free for them, so a bone and its shape keep one name. A clip naming the bone must be
/// renamed in its own file: the build says which.
pub fn rename(self: *RigDocument, bone: usize, name: []const u8) RenameError!void {
    Rig.checkName(name) catch |err| return switch (err) {
        error.RigNameEmpty => error.BoneNameEmpty,
        error.RigNameNotUtf8 => error.BoneNameNotUtf8,
    };
    const old = self.rig.bones[bone].name;
    if (std.mem.eql(u8, old, name)) return;
    if (self.rig.findBone(name) != null) return error.BoneNameTaken;
    const new = try self.dupe(name);
    const isOld = struct {
        fn check(text: []const u8, was: []const u8) bool {
            return std.mem.eql(u8, text, was);
        }
    }.check;
    for (self.bones()) |*each| {
        if (each.parent) |parent| if (isOld(parent, old)) {
            each.parent = new;
        };
    }
    self.bones()[bone].name = new;
    const slot_free = self.rig.findSlot(name) == null;
    const part_free = self.rig.findAttachment(name) == null;
    for (self.slots()) |*slot| {
        if (isOld(slot.bone, old)) slot.bone = new;
        if (part_free) if (slot.attachment) |shown| if (isOld(shown, old)) {
            slot.attachment = new;
        };
    }
    for (self.attachments()) |*attachment| {
        if (part_free and isOld(attachment.name, old)) attachment.name = new;
        if (attachment.mesh) |*mesh| {
            if (mesh.bone) |on| if (isOld(on, old)) {
                mesh.bone = new;
            };
            if (mesh.skin) |*skin| for (@constCast(skin.bones)) |*each| {
                if (isOld(each.*, old)) each.* = new;
            };
            if (mesh.weights) |weights| for (weights) |vertex| for (@constCast(vertex)) |*weight| {
                if (isOld(weight.bone, old)) weight.bone = new;
            };
        }
    }
    for (@constCast(self.rig.constraints)) |*constraint| {
        if (constraint.transform) |*transform| {
            if (isOld(transform.bone, old)) transform.bone = new;
            if (isOld(transform.target, old)) transform.target = new;
        }
        if (constraint.ik) |*ik| {
            for (@constCast(ik.bones)) |*each| if (isOld(each.*, old)) {
                each.* = new;
            };
            if (ik.target) |target| if (isOld(target, old)) {
                ik.target = new;
            };
        }
    }
    for (self.rig.groups) |group| for (@constCast(group.slots)) |*entry| {
        if (slot_free and isOld(entry.slot, old)) entry.slot = new;
        if (entry.tone_gradient) |*gradient| if (isOld(gradient.bone, old)) {
            gradient.bone = new;
        };
        if (entry.edge_fade) |*fade| if (isOld(fade.bone, old)) {
            fade.bone = new;
        };
    };
    for (self.rig.masks) |mask| for (@constCast(mask.bones)) |*entry| {
        if (isOld(entry.bone, old)) entry.bone = new;
    };
    if (slot_free) for (self.slots()) |*slot| if (isOld(slot.name, old)) {
        slot.name = new;
    };
    for (@constCast(self.authoring.pose.turns)) |*turn| if (isOld(turn.bone, old)) {
        turn.bone = new;
    };
    for (self.authoring.poses) |pose| for (@constCast(pose.pose.turns)) |*turn| if (isOld(turn.bone, old)) {
        turn.bone = new;
    };
    self.followed = null;
}

/// What `reparent` refuses, with why in the status line: a bone put under itself or a bone under it;
/// one whose old or new parent is scaled, sheared or mirrored, where it could not keep its place, size
/// and shape at once; and one the engine would refuse after — an ik chain whose child no longer hangs
/// from its parent.
pub const ReparentError = std.mem.Allocator.Error || RefusedError || error{ BoneParentCycle, BoneParentNotRigid };

/// `bone` hung from `parent` — `null` for a root — where it is at rest, its place and turn rewritten
/// relative to the new parent, its own scale and shear kept; the bones reordered so every parent comes
/// first, as the format asks.
pub fn reparent(self: *RigDocument, bone: usize, parent: ?usize) ReparentError!void {
    if (parent) |above| if (self.isUnder(above, bone)) {
        self.status.set("a bone cannot hang from itself or a bone under it", .{});
        return error.BoneParentCycle;
    };
    const arena = self.arena.allocator();
    const worlds = try self.restWorlds(arena);
    // Its place, size and shape are kept only between parents that turn and move it alone.
    const old_parent = self.findParent(bone);
    for ([_]?usize{ old_parent, parent }) |each| {
        const above = each orelse continue;
        if (!isRigid(angles.findInheritedFrame(worlds[above], self.rig.bones[bone].inherit))) {
            self.status.set("{s} is not moved: {s} is scaled, sheared or mirrored, so it could not keep its place and size", .{ self.rig.bones[bone].name, self.rig.bones[above].name });
            return error.BoneParentNotRigid;
        }
    }
    // The new order's room made before anything moves, so running out of memory moves nothing.
    const placed = try arena.alloc(bool, self.rig.bones.len);
    var sorted: std.ArrayList(Rig.Bone) = try .initCapacity(arena, self.rig.bones.len);
    var moved = self.rig.bones[bone];
    const origin: math.Vec2f = .{ .x = worlds[bone][3][0], .y = worlds[bone][3][1] };
    const world_angle = angles.findWorldAngle(worlds[bone]);
    const parent_world = if (parent) |above| worlds[above] else null;
    const place = angles.findPlaceInParent(parent_world, origin);
    moved.x = place.x;
    moved.y = place.y;
    moved.rotation = angles.findToParent(parent_world, moved.inherit, moved.shear_x, world_angle);
    moved.parent = if (parent) |above| self.rig.bones[above].name else null;
    const before = self.rig;
    const selected = self.selected;
    self.sortParentsFirst(bone, moved, placed, &sorted);
    self.revision += 1;
    self.followed = null;
    self.refuseUnreadable(before, self.authoring, "the reparent") catch |err| {
        self.selected = selected;
        // An ik chain is the usual reason: name it.
        for (self.rig.constraints) |constraint| {
            const ik = constraint.ik orelse continue;
            for (ik.bones) |each| if (std.mem.eql(u8, each, moved.name)) {
                self.status.set("{s} is not moved: the ik constraint {s} needs its bones to stay a parent and its child", .{ moved.name, constraint.name });
            };
        }
        return err;
    };
}

/// Whether `frame` only turns and moves: its axes of length one and square to each other, unmirrored.
fn isRigid(frame: math.Mat4f) bool {
    const tolerance = 1e-4;
    const x = frame[0];
    const y = frame[1];
    const x_length = @sqrt(x[0] * x[0] + x[1] * x[1]);
    const y_length = @sqrt(y[0] * y[0] + y[1] * y[1]);
    return @abs(x_length - 1) < tolerance and @abs(y_length - 1) < tolerance and @abs(x[0] * y[0] + x[1] * y[1]) < tolerance and x[0] * y[1] - x[1] * y[0] > 0;
}

/// The bones, `moved` in place of the one at `index`, reordered as little as it takes so each comes
/// after its parent, into a new list; the selection follows its bone. `placed` and `sorted` are room
/// for one per bone.
fn sortParentsFirst(self: *RigDocument, index: usize, moved: Rig.Bone, placed: []bool, sorted: *std.ArrayList(Rig.Bone)) void {
    const selected_name = if (self.selected) |at| self.rig.bones[at].name else null;
    @memset(placed, false);
    while (sorted.items.len < self.rig.bones.len) {
        for (self.rig.bones, placed, 0..) |held, *done, at| {
            if (done.*) continue;
            const bone = if (at == index) moved else held;
            const ready = if (bone.parent) |name| for (sorted.items) |each| {
                if (std.mem.eql(u8, each.name, name)) break true;
            } else false else true;
            if (!ready) continue;
            sorted.appendAssumeCapacity(bone);
            done.* = true;
        }
    }
    self.rig.bones = sorted.items;
    self.selected = if (selected_name) |name| self.rig.findBone(name) else null;
}

/// `bone` pointed at `world_angle` in the rig, at rest (0 right, 90 up).
pub fn setWorldAngle(self: *RigDocument, bone: usize, world_angle: f32) std.mem.Allocator.Error!void {
    const worlds = try self.restWorlds(self.arena.allocator());
    const parent = if (self.findParent(bone)) |above| worlds[above] else null;
    const moved = &self.bones()[bone];
    moved.rotation = angles.findToParent(parent, moved.inherit, moved.shear_x, world_angle);
}

/// `bone` started at `point` in the rig, at rest; what is under it moves with it.
pub fn moveJoint(self: *RigDocument, bone: usize, point: math.Vec2f) std.mem.Allocator.Error!void {
    const worlds = try self.restWorlds(self.arena.allocator());
    const parent = if (self.findParent(bone)) |above| worlds[above] else null;
    const place = angles.findPlaceInParent(parent, point);
    self.bones()[bone].x = place.x;
    self.bones()[bone].y = place.y;
}

/// `bone`'s end put at `point` in the rig, at rest: its turn and its length, measured along it.
pub fn moveEnd(self: *RigDocument, bone: usize, point: math.Vec2f) std.mem.Allocator.Error!void {
    const worlds = try self.restWorlds(self.arena.allocator());
    const origin: math.Vec2f = .{ .x = worlds[bone][3][0], .y = worlds[bone][3][1] };
    const dx = point.x - origin.x;
    const dy = point.y - origin.y;
    const distance = @sqrt(dx * dx + dy * dy);
    if (distance < 1e-3) return;
    try self.setWorldAngle(bone, std.math.radiansToDegrees(std.math.atan2(dy, dx)));
    // The length is the bone's own, which its world scale along it stretches.
    const scale = @sqrt(worlds[bone][0][0] * worlds[bone][0][0] + worlds[bone][0][1] * worlds[bone][0][1]);
    self.bones()[bone].length = if (scale > 0) distance / scale else distance;
}

// ---------------------------------------------------------------------------------------------------
// Shapes and slots.

/// A capsule along `bone`, a part of its own shown by the bone's first slot — a slot of its own if it
/// has none. A part the slot showed before, a sprite, stays among the rig's parts (`setShown`).
pub fn addShape(self: *RigDocument, bone: usize) std.mem.Allocator.Error!void {
    if (self.findShape(bone) != null) return;
    const arena = self.arena.allocator();
    const name = try self.findFreeName(self.rig.bones[bone].name);
    const length = @max(self.rig.bones[bone].length, 1);
    // Both lists made before either is set, so running out of memory adds nothing.
    const new_attachments = try std.mem.concat(arena, Rig.Attachment, &.{ self.rig.attachments, &.{.{ .name = name, .shape = .{ .length = length, .widths = .{ 8, 8 }, .color = "#c0c0c0" } }} });
    const slot = self.findSlot(bone);
    const new_slots = if (slot == null) try std.mem.concat(arena, Rig.Slot, &.{ self.rig.slots, &.{.{ .name = name, .bone = self.rig.bones[bone].name, .attachment = name }} }) else self.rig.slots;
    self.rig.attachments = new_attachments;
    self.rig.slots = new_slots;
    // A slot showing a sprite now shows the shape; the sprite's part stays, to be shown again.
    if (slot) |at| self.slots()[at].attachment = name;
    self.followed = null;
}

/// Slot `slot` showing the part at `attachment` — any of the rig's — or nothing.
pub fn setShown(self: *RigDocument, slot: usize, attachment: ?usize) void {
    self.slots()[slot].attachment = if (attachment) |index| self.rig.attachments[index].name else null;
    self.followed = null;
}

/// `bone`'s first slot shows nothing; the part stays, for a clip or the game to show.
pub fn removeShape(self: *RigDocument, bone: usize) void {
    const slot = self.findSlot(bone) orelse return;
    self.slots()[slot].attachment = null;
    self.followed = null;
}

/// `shape`'s color set to `rgb`, sRGB channels from 0 to 1, as the format's hex.
pub fn setShapeColor(self: *RigDocument, shape: *Rig.Shape, rgb: [3]f32) std.mem.Allocator.Error!void {
    var channels: [3]u8 = undefined;
    for (&channels, rgb) |*channel, value| channel.* = @intFromFloat(@round(std.math.clamp(value, 0, 1) * 255));
    shape.color = try std.fmt.allocPrint(self.arena.allocator(), "#{x:0>2}{x:0>2}{x:0>2}", .{ channels[0], channels[1], channels[2] });
}

/// Slot `slot` moved one place toward the front — drawn later — or the back.
pub fn moveSlot(self: *RigDocument, slot: usize, toward_front: bool) void {
    const all = self.slots();
    if (toward_front and slot + 1 < all.len) std.mem.swap(Rig.Slot, &all[slot], &all[slot + 1]);
    if (!toward_front and slot > 0) std.mem.swap(Rig.Slot, &all[slot], &all[slot - 1]);
}

// ---------------------------------------------------------------------------------------------------
// Following an edit: sides linked, a shape and the children kept with their bone's length.

/// The selected bone's edit this frame carried on: its shape's length and the children at its end
/// kept with its length, and — while sides are linked and the rig is built — everything of it copied to
/// its other side (`sides.zig`): its place, turn, length and shape, its tone left. Called once a frame,
/// after everything that edits; an edit shows as a difference from the last frame.
pub fn followEdits(self: *RigDocument) std.mem.Allocator.Error!void {
    const index = self.selected orelse {
        self.followed = null;
        return;
    };
    const now = Followed.read(self, index);
    if (self.followed) |before| if (before.bone == now.bone and before.revision == now.revision and !Followed.isSame(before, now)) {
        if (before.length != now.length) self.keepWithLength(index, before.length);
        if (self.authoring.link_sides and self.mode == .build) try self.copyToOtherSide(index);
    };
    self.followed = Followed.read(self, index);
}

/// `bone`'s shape, and the bones hanging at its end, moved from `old` to its length now: what was
/// in step with it stays so.
fn keepWithLength(self: *RigDocument, bone: usize, old: f32) void {
    const length = self.rig.bones[bone].length;
    if (self.findShape(bone)) |shape| if (shape.length == old) {
        shape.length = @max(length, 0);
    };
    const name = self.rig.bones[bone].name;
    for (self.bones()) |*child| {
        const parent = child.parent orelse continue;
        if (std.mem.eql(u8, parent, name) and child.x == old and child.y == 0) child.x = length;
    }
}

/// `bone`'s place, turn, length and shape copied to its other side, if it has one.
fn copyToOtherSide(self: *RigDocument, bone: usize) std.mem.Allocator.Error!void {
    const name = self.rig.bones[bone].name;
    const buffer = try self.allocator.alloc(u8, name.len);
    defer self.allocator.free(buffer);
    const other_name = sides.findOtherSide(buffer, name) orelse return;
    const other = self.rig.findBone(other_name) orelse return;
    const from = self.rig.bones[bone];
    const old_length = self.rig.bones[other].length;
    const to = &self.bones()[other];
    to.x = from.x;
    to.y = from.y;
    to.rotation = from.rotation;
    to.length = from.length;
    if (old_length != from.length) self.keepWithLength(other, old_length);
    const source = self.findShape(bone) orelse return;
    const target = self.findShape(other) orelse return;
    target.kind = source.kind;
    target.length = source.length;
    target.widths = source.widths;
    target.overlaps = source.overlaps;
    target.roundness = source.roundness;
    target.color = source.color;
}

// ---------------------------------------------------------------------------------------------------
// Test poses.

/// The turn the test pose gives `bone`, in degrees from its rest.
pub fn findTurn(self: *const RigDocument, bone: usize) f32 {
    const name = self.rig.bones[bone].name;
    for (self.authoring.pose.turns) |turn| if (std.mem.eql(u8, turn.bone, name)) return turn.degrees;
    return 0;
}

/// `bone` turned `degrees` from its rest in the test pose.
pub fn setTurn(self: *RigDocument, bone: usize, degrees: f32) std.mem.Allocator.Error!void {
    const name = self.rig.bones[bone].name;
    const turns: []RigAuthoring.Turn = @constCast(self.authoring.pose.turns);
    for (turns) |*turn| if (std.mem.eql(u8, turn.bone, name)) {
        turn.degrees = degrees;
        return;
    };
    self.authoring.pose.turns = try std.mem.concat(self.arena.allocator(), RigAuthoring.Turn, &.{ turns, &.{.{ .bone = name, .degrees = degrees }} });
}

/// The ik constraint `constraint` reaching for `point` in the rig, in the test pose.
pub fn setReach(self: *RigDocument, constraint: usize, point: math.Vec2f) std.mem.Allocator.Error!void {
    const name = self.rig.constraints[constraint].name;
    const reaches: []RigAuthoring.Reach = @constCast(self.authoring.pose.reaches);
    for (reaches) |*reach| if (std.mem.eql(u8, reach.constraint, name)) {
        reach.x = point.x;
        reach.y = point.y;
        return;
    };
    self.authoring.pose.reaches = try std.mem.concat(self.arena.allocator(), RigAuthoring.Reach, &.{ reaches, &.{.{ .constraint = name, .x = point.x, .y = point.y }} });
}

/// The test pose back at the rest: nothing moved, turned or reached for.
pub fn restPose(self: *RigDocument) void {
    self.authoring.pose = .{};
}

/// The test pose kept as `name`, in place of one of that name.
pub fn savePose(self: *RigDocument, name: []const u8) std.mem.Allocator.Error!void {
    const arena = self.arena.allocator();
    const kept: RigAuthoring.NamedPose = .{ .name = try self.dupe(name), .pose = (try RigAuthoring.clone(.{ .pose = self.authoring.pose }, arena)).pose };
    const poses: []RigAuthoring.NamedPose = @constCast(self.authoring.poses);
    for (poses) |*pose| if (std.mem.eql(u8, pose.name, name)) {
        pose.* = kept;
        return self.status.set("pose {s} kept again", .{name});
    };
    self.authoring.poses = try std.mem.concat(arena, RigAuthoring.NamedPose, &.{ poses, &.{kept} });
    self.status.set("pose {s} kept beside the rig", .{name});
}

/// The kept pose at `index` shown, the rig posed.
pub fn applyPose(self: *RigDocument, index: usize) std.mem.Allocator.Error!void {
    self.authoring.pose = (try RigAuthoring.clone(.{ .pose = self.authoring.poses[index].pose }, self.arena.allocator())).pose;
    self.mode = .pose;
}

pub fn removePose(self: *RigDocument, index: usize) std.mem.Allocator.Error!void {
    const poses = self.authoring.poses;
    self.authoring.poses = try std.mem.concat(self.arena.allocator(), RigAuthoring.NamedPose, &.{ poses[0..index], poses[index + 1 ..] });
}

/// The test pose's own transform for each bone, into `overrides`, one per bone — its rest turned and
/// the roots moved — or `null` for a bone the pose leaves at rest: what the rig is posed with.
pub fn findPoseOverrides(self: *const RigDocument, overrides: []?engine.rig2d.Skeleton.Local) void {
    const pose = self.authoring.pose;
    for (self.rig.bones, overrides, 0..) |bone, *override, index| {
        const turn = self.findTurn(index);
        const root = bone.parent == null and (pose.root[0] != 0 or pose.root[1] != 0);
        if (turn == 0 and !root) {
            override.* = null;
            continue;
        }
        var local = angles.findLocal(bone);
        local.rotation += turn;
        if (root) {
            local.x += pose.root[0];
            local.y += pose.root[1];
        }
        override.* = local;
    }
}

/// `played`, a rig of `skeleton` made from this document's rig, set to what the document shows: posed,
/// the test pose's overrides and each reach as its ik constraint's target, in the world `played` is
/// placed in; built, its rest — no override and no target. `overrides` is room for one per bone. Its
/// next `update` poses it so, as the game's would with those overrides and targets.
pub fn setUpPose(self: *const RigDocument, rigs: *engine.rig2d.RigSet, played: engine.rig2d.RigSet.Handle, skeleton: *const engine.rig2d.Skeleton, overrides: []?engine.rig2d.Skeleton.Local) void {
    std.debug.assert(overrides.len == skeleton.bones.len and skeleton.bones.len == self.rig.bones.len);
    if (self.mode == .pose) self.findPoseOverrides(overrides) else @memset(overrides, null);
    for (overrides, 0..) |override, bone| rigs.setOverride(played, @intCast(bone), override) catch unreachable;
    for (skeleton.rig.constraints, 0..) |constraint, index| {
        if (constraint.ik == null) continue;
        var target: ?math.Vec2f = null;
        if (self.mode == .pose) for (self.authoring.pose.reaches) |reach| {
            if (std.mem.eql(u8, reach.constraint, constraint.name)) target = .{ .x = reach.x, .y = reach.y };
        };
        rigs.setIkTarget(played, @intCast(index), target) catch unreachable;
    }
}

// ---------------------------------------------------------------------------------------------------
// Reference images.

/// A reference image of the texture `texture`, under the rig at its origin.
pub fn addReference(self: *RigDocument, texture: engine.asset.TextureHandle) std.mem.Allocator.Error!void {
    var text: [36]u8 = undefined;
    const uuid = std.fmt.bufPrint(&text, "{f}", .{texture}) catch unreachable;
    const reference: RigAuthoring.Reference = .{ .texture = try self.dupe(uuid) };
    self.authoring.references = try std.mem.concat(self.arena.allocator(), RigAuthoring.Reference, &.{ self.authoring.references, &.{reference} });
}

pub fn removeReference(self: *RigDocument, index: usize) std.mem.Allocator.Error!void {
    const held = self.authoring.references;
    self.authoring.references = try std.mem.concat(self.arena.allocator(), RigAuthoring.Reference, &.{ held[0..index], held[index + 1 ..] });
}

/// The reference images, writable.
pub fn references(self: *RigDocument) []RigAuthoring.Reference {
    return @constCast(self.authoring.references);
}

// ---------------------------------------------------------------------------------------------------
// The teaching aids' measures.

/// The height of a head in the rig's pixels, which the ruler counts the figure in: the one set, or
/// the span of the shape on the bone named `head`; `null` with neither.
pub fn findHeadHeight(self: *const RigDocument) ?f32 {
    if (self.authoring.head_height) |height| return if (height > 0) height else null;
    const head = self.rig.findBone("head") orelse return null;
    const shape = self.findShape(head) orelse return null;
    const span = shape.span();
    return if (span > 0) span else null;
}

// ---------------------------------------------------------------------------------------------------
// Tests.

const Fixture = struct {
    tmp: std.testing.TmpDir,
    directory: []u8,
    path: []u8,
    status: Status = .{},
    document: RigDocument = undefined,

    fn init(fixture: *Fixture, rig: Rig) !void {
        const allocator = std.testing.allocator;
        fixture.* = .{ .tmp = std.testing.tmpDir(.{}), .directory = undefined, .path = undefined };
        errdefer fixture.tmp.cleanup();
        fixture.directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &fixture.tmp.sub_path });
        errdefer allocator.free(fixture.directory);
        fixture.path = try std.fs.path.join(allocator, &.{ fixture.directory, "chibi.json" });
        errdefer allocator.free(fixture.path);
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        try rig.write(&out.writer);
        try fixture.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "chibi.json", .data = out.written() });
        try fixture.document.init(allocator, std.testing.io, &fixture.status, fixture.path, try asset.RigHandle.parse("00000000-0000-4000-8000-0000000000b1"));
    }

    /// The fixture with `rig` and a file `name` holding `bytes` beside it, before the rig is opened.
    fn tmpWrite(fixture: *Fixture, rig: Rig, name: []const u8, bytes: []const u8) !void {
        fixture.* = .{ .tmp = std.testing.tmpDir(.{}), .directory = undefined, .path = undefined };
        try fixture.tmp.dir.writeFile(std.testing.io, .{ .sub_path = name, .data = bytes });
        const allocator = std.testing.allocator;
        fixture.directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &fixture.tmp.sub_path });
        fixture.path = try std.fs.path.join(allocator, &.{ fixture.directory, "chibi.json" });
        try fixture.writeRig(rig);
        try fixture.document.init(allocator, std.testing.io, &fixture.status, fixture.path, try asset.RigHandle.parse("00000000-0000-4000-8000-0000000000b1"));
    }

    /// `rig` written as its file, as something other than the document writes it.
    fn writeRig(fixture: *Fixture, rig: Rig) !void {
        var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer out.deinit();
        try rig.write(&out.writer);
        try fixture.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "chibi.json", .data = out.written() });
    }

    fn deinit(fixture: *Fixture) void {
        fixture.document.deinit();
        std.testing.allocator.free(fixture.path);
        std.testing.allocator.free(fixture.directory);
        fixture.tmp.cleanup();
    }

    /// One frame's session around `edit`, as the application runs one.
    fn frame(fixture: *Fixture, edit: anytype) !void {
        try fixture.document.beginEdit();
        try edit.run(&fixture.document);
        try fixture.document.followEdits();
        try fixture.document.commitEdit();
    }

    fn read(fixture: *Fixture, name: []const u8) ![]u8 {
        return fixture.tmp.dir.readFileAlloc(std.testing.io, name, std.testing.allocator, .limited(1 << 20));
    }
};

const starter = @import("starter.zig");

test "a rig opened and saved unchanged writes the bytes it was read from" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const before = try fixture.read("chibi.json");
    defer std.testing.allocator.free(before);
    try std.testing.expect(try fixture.document.save());
    const after = try fixture.read("chibi.json");
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    try std.testing.expectEqual(@as(usize, 11), fixture.document.rig.bones.len);
    // Nothing kept beside it yet, so no editor file is made.
    if (fixture.tmp.dir.access(std.testing.io, "chibi.editor.json", .{})) |_| return error.TestUnexpectedFile else |_| {}
}

test "each edit is one step undone and redone: a bone added, renamed, reparented, moved and removed" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const torso = document.rig.findBone("torso").?;
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            _ = try d.addBone(d.rig.findBone("head").?);
        }
    });
    try std.testing.expectEqual(@as(usize, 12), document.rig.bones.len);
    const added = document.selected.?;
    try std.testing.expectEqualStrings("head", document.rig.bones[added].parent.?);
    // It starts at its parent's end, a shape along it shown in a slot of its own.
    try std.testing.expectEqual(@as(f32, 30), document.rig.bones[added].x);
    try std.testing.expectEqual(@as(f32, 20), document.findShape(added).?.length);
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.rename(d.selected.?, "hat");
        }
    });
    try std.testing.expectEqualStrings("hat", document.rig.slots[document.findSlot(document.rig.findBone("hat").?).?].bone);
    // The slot and part made with it follow its name.
    try std.testing.expect(document.rig.findSlot("hat") != null);
    try std.testing.expect(document.rig.findAttachment("hat") != null);
    try document.rig.validate();
    try std.testing.expectError(error.BoneNameTaken, document.rename(document.rig.findBone("hat").?, "torso"));
    try std.testing.expectError(error.BoneNameEmpty, document.rename(document.rig.findBone("hat").?, ""));

    // Reparented where it is: its place at rest is kept.
    var before_worlds: [12]math.Mat4f = undefined;
    document.computeRestWorlds(&before_worlds);
    const hat_before = before_worlds[document.rig.findBone("hat").?];
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.reparent(d.rig.findBone("hat").?, null);
        }
    });
    var after_worlds: [12]math.Mat4f = undefined;
    document.computeRestWorlds(&after_worlds);
    const hat_after = after_worlds[document.rig.findBone("hat").?];
    try std.testing.expectApproxEqAbs(hat_before[3][1], hat_after[3][1], 1e-3);
    try std.testing.expectApproxEqAbs(angles.findWorldAngle(hat_before), angles.findWorldAngle(hat_after), 1e-3);
    try std.testing.expectEqual(@as(?[]const u8, null), document.rig.bones[document.rig.findBone("hat").?].parent);
    try std.testing.expectError(error.BoneParentCycle, document.reparent(torso, document.rig.findBone("upper_arm_r").?));

    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.moveJoint(d.rig.findBone("hat").?, .{ .x = 5, .y = 120 });
        }
    });
    try std.testing.expectEqual(@as(f32, 120), document.rig.bones[document.rig.findBone("hat").?].y);
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.removeBone(d.rig.findBone("torso").?);
        }
    });
    // The torso took everything under it, and every constraint and group entry naming them.
    try std.testing.expectEqual(@as(usize, 2), document.rig.bones.len);
    try std.testing.expectEqual(@as(usize, 0), document.rig.constraints.len);
    try std.testing.expectEqual(@as(usize, 0), document.rig.groups.len);
    try document.rig.validate();

    // Five steps, each undone in turn back to the file as read.
    for (0..5) |_| try document.undo();
    try std.testing.expect(!document.isDirty());
    try std.testing.expectEqual(@as(usize, 11), document.rig.bones.len);
    try std.testing.expect(!document.history.canUndo());
    for (0..5) |_| try document.redo();
    try std.testing.expectEqual(@as(usize, 2), document.rig.bones.len);
    try std.testing.expect(document.isDirty());
}

test "a linked side follows its other side's place, turn, length and shape, and keeps its tone; unlinked, it is left" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    document.selected = document.rig.findBone("upper_arm_r").?;
    try fixture.frame(struct {
        fn run(_: *RigDocument) !void {}
    });
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            const arm = d.selected.?;
            d.bones()[arm].rotation = -140;
            d.bones()[arm].length = 26;
            d.findShape(arm).?.widths = .{ 12, 10 };
        }
    });
    const left = document.rig.findBone("upper_arm_l").?;
    try std.testing.expectEqual(@as(f32, -140), document.rig.bones[left].rotation);
    try std.testing.expectEqual(@as(f32, 26), document.rig.bones[left].length);
    try std.testing.expectEqual([2]f32{ 12, 10 }, document.findShape(left).?.widths);
    // Its shape and the lower arm at its end kept with its new length, on both sides.
    try std.testing.expectEqual(@as(f32, 26), document.findShape(left).?.length);
    try std.testing.expectEqual(@as(f32, 26), document.rig.bones[document.rig.findBone("lower_arm_l").?].x);
    try std.testing.expectEqual(@as(f32, 26), document.rig.bones[document.rig.findBone("lower_arm_r").?].x);
    // Its far tone is its own.
    try std.testing.expectEqual(starter.far_tone, document.findGroupSlot(document.findSlot(left).?).?.tone);
    // One step back takes both sides back.
    try document.undo();
    try std.testing.expectEqual(@as(f32, -160), document.rig.bones[left].rotation);

    document.authoring.link_sides = false;
    try fixture.frame(struct {
        fn run(_: *RigDocument) !void {}
    });
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            d.bones()[d.selected.?].rotation = -100;
        }
    });
    try std.testing.expectEqual(@as(f32, -160), document.rig.bones[left].rotation);
}

test "a save the engine would refuse is refused by name, its file left as it was" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const before = try fixture.read("chibi.json");
    defer std.testing.allocator.free(before);
    try document.beginEdit();
    document.findShape(document.rig.findBone("head").?).?.widths = .{ 0, 32 };
    try std.testing.expect(!try document.save());
    try std.testing.expect(std.mem.indexOf(u8, fixture.status.message.text(), "RigShapeWidthInvalid") != null);
    const after = try fixture.read("chibi.json");
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    try std.testing.expect(document.isDirty());
}

test "test poses and reference images are kept in the editor's file beside the rig, which stays the engine's" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const rig_before = try fixture.read("chibi.json");
    defer std.testing.allocator.free(rig_before);
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.setTurn(d.rig.findBone("upper_arm_r").?, 40);
            d.authoring.pose.root = .{ 0, -10 };
            try d.savePose("crouch");
            try d.addReference(try engine.asset.TextureHandle.parse("00000000-0000-4000-8000-000000000002"));
            d.references()[0].opacity = 0.3;
        }
    });
    try std.testing.expect(try document.save());
    const rig_after = try fixture.read("chibi.json");
    defer std.testing.allocator.free(rig_after);
    try std.testing.expectEqualStrings(rig_before, rig_after);

    var reopened: RigDocument = undefined;
    try reopened.init(std.testing.allocator, std.testing.io, &fixture.status, fixture.path, document.handle);
    defer reopened.deinit();
    try std.testing.expectEqualStrings("crouch", reopened.authoring.poses[0].name);
    try std.testing.expectEqual(@as(f32, -10), reopened.authoring.poses[0].pose.root[1]);
    try std.testing.expectEqual(@as(f32, 40), reopened.findTurn(reopened.rig.findBone("upper_arm_r").?));
    try std.testing.expectEqual(@as(f32, 0.3), reopened.authoring.references[0].opacity);
    // Back at rest, then the kept pose shown again.
    reopened.restPose();
    try std.testing.expect(reopened.authoring.pose.isRest());
    try reopened.applyPose(0);
    try std.testing.expectEqual(@as(f32, 40), reopened.findTurn(reopened.rig.findBone("upper_arm_r").?));
    try std.testing.expectEqual(Mode.pose, reopened.mode);
    // The pose's own transforms: the arm turned from its rest, the root moved, the rest left.
    var overrides: [11]?engine.rig2d.Skeleton.Local = undefined;
    reopened.findPoseOverrides(&overrides);
    try std.testing.expectEqual(@as(f32, -120), overrides[reopened.rig.findBone("upper_arm_r").?].?.rotation);
    try std.testing.expectEqual(@as(f32, -10), overrides[0].?.y);
    try std.testing.expectEqual(@as(?engine.rig2d.Skeleton.Local, null), overrides[reopened.rig.findBone("head").?]);
}

test "an autosave writes the rig two seconds after its last change, and one the engine would refuse waits for the next" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            d.bones()[d.rig.findBone("head").?].length = 33;
        }
    });
    try document.tick(1);
    try std.testing.expect(document.isDirty());
    try document.tick(1.5);
    try std.testing.expect(!document.isDirty());
    const written = try fixture.read("chibi.json");
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.indexOf(u8, written, "\"length\": 33") != null);
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            d.findShape(d.rig.findBone("head").?).?.widths = .{ -1, 1 };
        }
    });
    try document.tick(3);
    try std.testing.expect(document.isDirty());
    try std.testing.expectEqual(@as(?f32, null), document.unsaved_for);
}

test "each edit of a rig document fails each allocation cleanly: out of memory leaves the document as it was, or the edit is made whole" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const Op = enum { add_bone, rename, reparent, turn, save_pose, remove_bone, add_shape, undo_redo };
    for (std.enums.values(Op)) |op| {
        var index: usize = 0;
        while (true) : (index += 1) {
            var failing: std.testing.FailingAllocator = .init(std.testing.allocator, .{ .fail_index = index });
            var document: RigDocument = undefined;
            document.init(failing.allocator(), std.testing.io, &fixture.status, fixture.path, fixture.document.handle) catch |err| {
                try std.testing.expectEqual(error.OutOfMemory, err);
                continue;
            };
            defer document.deinit();
            const arm = document.rig.findBone("upper_arm_r").?;
            const before = try History.writeBytes(std.testing.allocator, document.rig, document.authoring);
            defer std.testing.allocator.free(before);
            const result: anyerror!void = switch (op) {
                .add_bone => if (document.addBone(arm)) |_| {} else |err| err,
                .rename => document.rename(arm, "arm_front"),
                .reparent => document.reparent(document.rig.findBone("head").?, null),
                .turn => document.setTurn(arm, 30),
                .save_pose => document.savePose("kept"),
                .remove_bone => document.removeBone(arm),
                .add_shape => document.addShape(0),
                .undo_redo => steps: {
                    document.beginEdit() catch |err| break :steps err;
                    _ = document.addBone(arm) catch |err| break :steps err;
                    document.commitEdit() catch |err| break :steps err;
                    document.undo() catch |err| break :steps err;
                    break :steps document.redo();
                },
            };
            const after = try History.writeBytes(std.testing.allocator, document.rig, document.authoring);
            defer std.testing.allocator.free(after);
            if (result) |_| {
                // Made whole: the rig changed, and is one the engine reads.
                try std.testing.expect(!std.mem.eql(u8, before, after));
            } else |err| {
                try std.testing.expectEqual(error.OutOfMemory, err);
                // The history's steps change the rig as they go; every other edit left it as it was.
                if (op != .undo_redo) try std.testing.expectEqualStrings(before, after);
            }
            try document.rig.validate();
            if (!failing.has_induced_failure) break;
        }
    }
}

test "a bone a kept mesh is weighted to is not removed, the mesh named, and the rig left as it was" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 8, "bones": [{"name": "root"}, {"name": "torso", "parent": "root", "length": 10}, {"name": "cape", "parent": "root", "length": 10}],
        \\ "slots": [{"name": "cape", "bone": "cape", "attachment": "cape"}],
        \\ "attachments": [{"name": "cape", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "cape", "mesh": {"grid": {"columns": 1, "rows": 2}, "bone": "cape", "skin": {"bones": ["cape", "torso"]}}}]}
    );
    var fixture: Fixture = undefined;
    try fixture.init(rig);
    defer fixture.deinit();
    const document = &fixture.document;
    try std.testing.expectError(error.BoneInMesh, document.removeBone(document.rig.findBone("torso").?));
    try std.testing.expect(std.mem.indexOf(u8, fixture.status.message.text(), "cape") != null);
    try std.testing.expectEqual(@as(usize, 3), document.rig.bones.len);
    // The cape's own bone goes with its slot and the part only that slot shows.
    try document.removeBone(document.rig.findBone("cape").?);
    try std.testing.expectEqual(@as(usize, 0), document.rig.attachments.len);
    try document.rig.validate();
    // The last root stays.
    try std.testing.expectError(error.BoneLastRoot, document.removeBone(0));
}

test "a reparent breaking an ik chain is refused naming the constraint, and one under a stretched parent is refused" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const before = try History.writeBytes(std.testing.allocator, document.rig, document.authoring);
    defer std.testing.allocator.free(before);
    try std.testing.expectError(error.RigWouldBeRefused, document.reparent(document.rig.findBone("lower_leg_r").?, document.rig.findBone("torso").?));
    try std.testing.expect(std.mem.indexOf(u8, fixture.status.message.text(), "leg_r_ik") != null);
    const after = try History.writeBytes(std.testing.allocator, document.rig, document.authoring);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    // Under a parent stretched along itself, a bone could not keep both its place and its size.
    document.bones()[document.rig.findBone("torso").?].scale_x = 2;
    try std.testing.expectError(error.BoneParentNotRigid, document.reparent(document.rig.findBone("head").?, null));
    try std.testing.expectError(error.BoneParentNotRigid, document.reparent(document.rig.findBone("upper_leg_l").?, document.rig.findBone("torso").?));
}

test "renaming a bone renames it in every test pose, and a clip keying its slot by the old name is refused by the build's check" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const arm = document.rig.findBone("upper_arm_r").?;
    try document.setTurn(arm, 20);
    try document.savePose("wave");
    try document.rename(arm, "arm_front");
    try std.testing.expectEqualStrings("arm_front", document.authoring.pose.turns[0].bone);
    try std.testing.expectEqualStrings("arm_front", document.authoring.poses[0].pose.turns[0].bone);
    // Its slot and part follow its name, so a clip naming the slot by the old one no longer matches the
    // rig — which the build reports (`RigClip.checkAgainst`), naming it.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const clip = try asset.RigClip.parse(arena.allocator(),
        \\{"format": "egg9.rig_clip", "version": 5, "rig": "00000000-0000-4000-8000-0000000000b1", "duration": 1,
        \\ "slots": [{"slot": "upper_arm_r", "color": [{"time": 0, "color": [1, 1, 1, 1]}]}]}
    );
    const mismatch = clip.checkAgainst(document.rig).?;
    try std.testing.expectEqual(asset.RigClip.Mismatch.What.slot, mismatch.what);
    try std.testing.expectEqualStrings("upper_arm_r", mismatch.name);
    try std.testing.expectError(error.BoneNameNotUtf8, document.rename(arm, "\xff"));
}

test "removing a bone takes its turns and its chains' reaches out of every test pose" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const leg = document.rig.findBone("lower_leg_r").?;
    try document.setTurn(leg, 15);
    try document.setReach(document.findReachingConstraint(leg).?, .{ .x = 1, .y = 2 });
    try document.savePose("kick");
    try document.removeBone(document.rig.findBone("upper_leg_r").?);
    try std.testing.expectEqual(@as(usize, 0), document.authoring.pose.turns.len);
    try std.testing.expectEqual(@as(usize, 0), document.authoring.pose.reaches.len);
    try std.testing.expectEqual(@as(usize, 0), document.authoring.poses[0].pose.turns.len);
    try std.testing.expectEqual(@as(usize, 0), document.authoring.poses[0].pose.reaches.len);
    // A bone made later under the old name starts unturned.
    const added = try document.addBone(0);
    try document.rename(added, "lower_leg_r");
    try std.testing.expectEqual(@as(f32, 0), document.findTurn(added));
}

test "a new shape on a slot showing a sprite keeps the sprite among the parts, to be shown again" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const rig = try Rig.parse(arena.allocator(),
        \\{"format": "egg9.rig", "version": 8, "bones": [{"name": "root"}, {"name": "arm", "parent": "root", "length": 10}],
        \\ "slots": [{"name": "arm", "bone": "arm", "attachment": "arm_art"}],
        \\ "attachments": [{"name": "arm_art", "atlas": "00000000-0000-4000-8000-000000000001", "sprite": "arm"}]}
    );
    var fixture: Fixture = undefined;
    try fixture.init(rig);
    defer fixture.deinit();
    const document = &fixture.document;
    try document.addShape(1);
    try std.testing.expect(document.findShape(1) != null);
    try std.testing.expectEqual(@as(usize, 2), document.rig.attachments.len);
    document.setShown(0, document.rig.findAttachment("arm_art").?);
    try std.testing.expectEqualStrings("arm_art", document.rig.slots[0].attachment.?);
    try document.rig.validate();
}

test "a name taken however long it is gets a free one, never a loop" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const long = "a_bone_named_far_past_any_buffer_a_name_fits_in_on_the_stack_of_the_function_that_numbers_it";
    const first = try document.addBone(0);
    try document.rename(first, long);
    try std.testing.expectEqualStrings(long ++ "_2", try document.findFreeName(long));
}

test "an index held across frames is stale once the bones are replaced, reordered or removed" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const held = document.revision;
    const last = document.rig.bones.len - 1;
    try std.testing.expect(document.isBoneLive(last, held));
    try document.removeBone(document.rig.findBone("upper_arm_l").?);
    try std.testing.expect(!document.isBoneLive(last, held));
    try std.testing.expect(!document.isBoneLive(last, document.revision));
    try std.testing.expect(!document.isConstraintLive(0, held));
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            _ = try d.addBone(0);
        }
    });
    const now = document.revision;
    try document.undo();
    try std.testing.expect(!document.isBoneLive(0, now));
}

test "an editor file that cannot be read is never written over unless the user chooses, and the rig still saves" {
    var fixture: Fixture = undefined;
    // The warning the unreadable file is opened with is this test's to provoke.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    fixture.tmpWrite(starter.rig, "chibi.editor.json", "{\"format\": \"egg9.rig_editor\", \"version\": 2, \"data\": {}}") catch |err| {
        std.testing.log_level = level;
        return err;
    };
    std.testing.log_level = level;
    defer fixture.deinit();
    const document = &fixture.document;
    try std.testing.expectEqual(@as(?anyerror, error.RigEditorVersionUnsupported), document.authoring_refused);
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            try d.savePose("new");
            d.bones()[1].length = 41;
        }
    });
    try std.testing.expect(try document.save());
    try std.testing.expect(std.mem.indexOf(u8, fixture.status.message.text(), "left as it is") != null);
    const kept = try fixture.read("chibi.editor.json");
    defer std.testing.allocator.free(kept);
    try std.testing.expectEqualStrings("{\"format\": \"egg9.rig_editor\", \"version\": 2, \"data\": {}}", kept);
    const rig_file = try fixture.read("chibi.json");
    defer std.testing.allocator.free(rig_file);
    try std.testing.expect(std.mem.indexOf(u8, rig_file, "\"length\": 41") != null);
    // Chosen: written over with what the editor holds.
    try std.testing.expect(try document.overwriteAuthoring());
    const written = try fixture.read("chibi.editor.json");
    defer std.testing.allocator.free(written);
    try std.testing.expect(std.mem.indexOf(u8, written, "\"new\"") != null);
}

test "a file changed on disk is read again while the rig is saved, and holds every save while it is not" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    // Rewritten by something else — a script — with a longer head.
    var changed = starter.rig;
    var rewritten: [11]Rig.Bone = undefined;
    @memcpy(&rewritten, starter.rig.bones);
    rewritten[2].length = 50;
    changed.bones = &rewritten;
    try fixture.writeRig(changed);
    try document.tick(1.1);
    try std.testing.expectEqual(@as(f32, 50), document.rig.bones[2].length);
    try std.testing.expect(!document.changed_on_disk);

    // Changed again while an edit here is unsaved: not written over, by an autosave or a save.
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            d.bones()[1].length = 44;
        }
    });
    rewritten[2].length = 60;
    try fixture.writeRig(changed);
    try document.tick(1.1);
    try std.testing.expect(document.changed_on_disk);
    try document.tick(5);
    try std.testing.expect(!try document.save());
    const on_disk = try fixture.read("chibi.json");
    defer std.testing.allocator.free(on_disk);
    try std.testing.expect(std.mem.indexOf(u8, on_disk, "\"length\": 60") != null);
    // Keep mine: these changes written over it.
    try std.testing.expect(try document.keepMine());
    const mine = try fixture.read("chibi.json");
    defer std.testing.allocator.free(mine);
    try std.testing.expect(std.mem.indexOf(u8, mine, "\"length\": 44") != null);
}

test "a hand or a foot dragged in a pose moves its ik chain to reach it, and the rest stays as built" {
    var fixture: Fixture = undefined;
    try fixture.init(starter.rig);
    defer fixture.deinit();
    const document = &fixture.document;
    const leg = document.rig.findBone("lower_leg_r").?;
    const target: math.Vec2f = .{ .x = 18, .y = 10 };
    try fixture.frame(struct {
        fn run(d: *RigDocument) !void {
            d.mode = .pose;
            // What the view does as the foot is dragged: the chain ending at it reaches for the cursor.
            try d.setReach(d.findReachingConstraint(d.rig.findBone("lower_leg_r").?).?, .{ .x = 18, .y = 10 });
        }
    });
    var skeleton = try engine.rig2d.Skeleton.init(std.testing.allocator, &document.rig, &.{ .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 } }, null);
    defer skeleton.deinit();
    var rigs: engine.rig2d.RigSet = .init(std.testing.allocator);
    defer rigs.deinit();
    const played = try rigs.add(&skeleton);
    // Placed in the rig's pixels, as the view places it.
    const ppu = document.rig.pixels_per_unit;
    _ = try rigs.setPlacement(played, .{ .{ ppu, 0, 0, 0 }, .{ 0, ppu, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 0, 0, 0, 1 } });
    var overrides: [11]?engine.rig2d.Skeleton.Local = undefined;
    document.setUpPose(&rigs, played, &skeleton, &overrides);
    _ = try rigs.update(0);
    const foot = engine.rig2d.Skeleton.placePoint(try rigs.boneTransform(played, @intCast(leg)), .{ .x = document.rig.bones[leg].length, .y = 0 });
    try std.testing.expectApproxEqAbs(target.x, foot.x, 0.05);
    try std.testing.expectApproxEqAbs(target.y, foot.y, 0.05);
    // The knee bends forward, as the chain's bend says, and the rig's own numbers are untouched.
    const knee = try rigs.boneTransform(played, @intCast(leg));
    try std.testing.expect(knee[3][0] > target.x / 2);
    try std.testing.expectEqual(@as(f32, 180), document.rig.bones[document.rig.findBone("upper_leg_r").?].rotation);
    // Built again, the rest: the foot back under the hip.
    document.mode = .build;
    document.setUpPose(&rigs, played, &skeleton, &overrides);
    _ = try rigs.update(0);
    const rest_foot = engine.rig2d.Skeleton.placePoint(try rigs.boneTransform(played, @intCast(leg)), .{ .x = document.rig.bones[leg].length, .y = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 0), rest_foot.x, 1e-3);
    try std.testing.expectApproxEqAbs(@as(f32, 0), rest_foot.y, 1e-3);
}
