//! The animators the editor edits, each read from its source file, and served, edits included,
//! through `assets` — to the editor's drawing and to the game it plays (`editor/CLAUDE.md`, the
//! animator).
//!
//! `seed` reads an animator; the inspector edits `Edited.animator` in place and says so (`touch`), and
//! an undo or a redo puts a value back (`set`). Each change bumps the animator's `revision`, which
//! anything built from it compares.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const asset = @import("asset");
const utils = @import("utils");
const assets_overlay = @import("../assets/assets_overlay.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const Status = @import("../ui/Status.zig");

const Assets = engine.Assets;
const Animator = engine.animation.Animator;
const Handle = engine.asset.AnimatorHandle;
const storage = engine.scene.storage;
const log = std.log.scoped(.editor);

const AnimatorEdits = @This();

/// One animator being edited. Allocated once and kept where it is for as long as the store holds it —
/// a re-read included — so a pointer to its animator stays valid through a frame.
pub const Edited = struct {
    /// As it is now: what the inspector edits.
    animator: Animator,
    /// As last read from or written to the source — what `isModified` measures against.
    saved: Animator,
    /// The source file, absolute.
    source_path: []u8,
    /// Bumped by every change and by a re-read: what anything built from the animator compares.
    revision: u32 = 0,
    /// `animator` as its file, as it was at `bytes_revision`: what `assets` serves.
    bytes: []u8 = &.{},
    bytes_revision: ?u32 = null,

    pub fn isModified(self: *const Edited) bool {
        return !storage.eql(Animator, self.animator, self.saved);
    }

    /// Written to the source: this is what is on disk now.
    pub fn markSaved(self: *Edited) void {
        self.saved = self.animator;
    }

    /// `animator` was changed in place.
    pub fn touch(self: *Edited) void {
        self.revision +%= 1;
    }

    /// `animator` as its file, written again only when it changed since it last was.
    fn serve(self: *Edited, allocator: std.mem.Allocator) ![]const u8 {
        if (self.bytes_revision == self.revision) return self.bytes;
        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        engine.scene2d.saveAnimator(self.animator, &out.writer, null) catch |err| switch (err) {
            // Written into memory: a write that fails is out of memory.
            error.WriteFailed => return error.OutOfMemory,
            else => |e| return e,
        };
        const bytes = try out.toOwnedSlice();
        allocator.free(self.bytes);
        self.bytes = bytes;
        self.bytes_revision = self.revision;
        return bytes;
    }
};

allocator: std.mem.Allocator,
/// What `assets` serves everything else from.
inner: Assets,
/// `null` for an animator whose source could not be read: drawn from what `inner` serves, and not
/// edited.
animators: std.AutoArrayHashMapUnmanaged(Handle, ?*Edited) = .empty,

pub fn init(allocator: std.mem.Allocator, inner: Assets) AnimatorEdits {
    return .{ .allocator = allocator, .inner = inner };
}

pub fn deinit(self: *AnimatorEdits) void {
    for (self.animators.values()) |held| if (held) |edited| self.destroy(edited);
    self.animators.deinit(self.allocator);
}

/// Start editing `handle` from its source's `bytes`, replacing any edits held for it — in the same
/// `Edited`, so a pointer to its animator stays valid. A failure changes nothing; the parser's
/// complaint is logged.
pub fn seed(self: *AnimatorEdits, handle: Handle, source_path: []const u8, bytes: []const u8) engine.scene2d.AnimatorParseError!void {
    var diagnostics: storage.Diagnostics = .{};
    const parsed = engine.scene2d.parseAnimator(self.allocator, bytes, &diagnostics) catch |err| {
        if (err != error.OutOfMemory) log.warn("{s}: {t} {f}", .{ source_path, err, diagnostics });
        return err;
    };
    const path = try self.allocator.dupe(u8, source_path);
    errdefer self.allocator.free(path);
    const entry = try self.animators.getOrPut(self.allocator, handle);
    const existing = if (entry.found_existing) entry.value_ptr.* else null;
    const edited = existing orelse self.allocator.create(Edited) catch |err| {
        if (!entry.found_existing) _ = self.animators.swapRemove(handle);
        return err;
    };
    const next_revision: u32 = if (existing) |old| old.revision +% 1 else 0;
    if (existing) |old| {
        self.allocator.free(old.source_path);
        self.allocator.free(old.bytes);
    }
    edited.* = .{ .animator = parsed, .saved = parsed, .source_path = path, .revision = next_revision };
    entry.value_ptr.* = edited;
}

/// Start editing `handle` from its source, which `registry_index` names (`seed`): an animator the
/// registry lacks is `error.AssetUnregistered`, and a source that cannot be read or parsed its own error.
pub fn readSource(self: *AnimatorEdits, io: std.Io, registry_index: *const RegistryIndex, handle: Handle) (std.Io.Dir.ReadFileAllocError || engine.scene2d.AnimatorParseError || error{AssetUnregistered})!void {
    const entry = RegistryIndex.find(RegistryIndex.Animator, registry_index.animators, handle) orelse return error.AssetUnregistered;
    const path = try registry_index.makeSourcePath(self.allocator, entry.source_path);
    defer self.allocator.free(path);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, self.allocator, .limited(asset.max_source_bytes));
    defer self.allocator.free(bytes);
    try self.seed(handle, path, bytes);
}

/// `readSource`, and an animator whose source cannot be read drawn from what the assets serve and not
/// editable, with a warning saying why (`markUnreadable`); out of memory, it is read next time.
pub fn seedSource(self: *AnimatorEdits, io: std.Io, registry_index: *const RegistryIndex, handle: Handle) std.mem.Allocator.Error!void {
    self.readSource(io, registry_index, handle) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("animator {f}: cannot read its source ({t}); it is drawn as built and cannot be edited", .{ handle, err });
            try self.markUnreadable(handle);
        },
    };
}

/// Every animator edited since it was read or saved, written to its source. How many were; `null` when
/// one could not be, the reason in `status`.
pub fn saveModified(self: *AnimatorEdits, io: std.Io, status: *Status) std.mem.Allocator.Error!?usize {
    var saved: usize = 0;
    for (self.animators.values()) |held| {
        const edited = held orelse continue;
        if (!edited.isModified()) continue;
        var out: std.Io.Writer.Allocating = .init(self.allocator);
        defer out.deinit();
        var diagnostics: storage.Diagnostics = .{};
        engine.scene2d.saveAnimator(edited.animator, &out.writer, &diagnostics) catch |err| switch (err) {
            // Written into memory: a write that fails is out of memory.
            error.WriteFailed => return error.OutOfMemory,
            else => {
                status.set("save failed: {s}: {t} {f}", .{ edited.source_path, err, diagnostics });
                return null;
            },
        };
        utils.file.writeAtomically(io, edited.source_path, out.written()) catch |err| {
            status.set("save failed: {s}: {t}", .{ edited.source_path, err });
            return null;
        };
        edited.markSaved();
        saved += 1;
    }
    return saved;
}

/// Remember that `handle`'s source could not be read, so it is not tried every frame. An animator
/// already read stays as it is: something may hold a pointer to it.
pub fn markUnreadable(self: *AnimatorEdits, handle: Handle) std.mem.Allocator.Error!void {
    const entry = try self.animators.getOrPut(self.allocator, handle);
    if (!entry.found_existing) entry.value_ptr.* = null;
}

/// Whether `handle` has been seeded or tried.
pub fn isKnown(self: *const AnimatorEdits, handle: Handle) bool {
    return self.animators.contains(handle);
}

/// The animator being edited, or `null` if it is not — never seeded, or its source unreadable.
pub fn get(self: *const AnimatorEdits, handle: Handle) ?*Edited {
    return self.animators.get(handle) orelse null;
}

/// `handle`'s revision, or 0 for an animator not being edited.
pub fn revision(self: *const AnimatorEdits, handle: Handle) u32 {
    const edited = self.get(handle) orelse return 0;
    return edited.revision;
}

/// Make `handle` exactly `value` — an undo or a redo.
pub fn set(self: *AnimatorEdits, handle: Handle, value: Animator) void {
    const edited = self.get(handle) orelse return;
    edited.animator = value;
    edited.touch();
}

/// The `Assets` of `inner` with every animator being edited answered from here, edits included.
/// Everything else — loads and unloads too, so counting stays `inner`'s — is forwarded. An animator not
/// loaded through it is `null` as ever: the edits are what a loaded animator holds, not a way around
/// loading it.
pub fn assets(self: *AnimatorEdits) Assets {
    return .{ .ctx = self, .vtab = &served };
}

const served = assets_overlay.vtable(AnimatorEdits, "inner", Answers);

/// The entries the overlay answers itself (`assets_overlay`): only `animatorBytes`.
const Answers = struct {
    pub fn animatorBytes(ctx: *anyopaque, handle: Handle) ?[]const u8 {
        const self: *AnimatorEdits = @ptrCast(@alignCast(ctx));
        const loaded = self.inner.animatorBytes(handle) orelse return null;
        const edited = self.get(handle) orelse return loaded;
        return edited.serve(self.allocator) catch |err| {
            log.warn("animator {f}: cannot serve its edits ({t}); its file is served", .{ handle, err });
            return loaded;
        };
    }
};

fn destroy(self: *AnimatorEdits, edited: *Edited) void {
    self.allocator.free(edited.source_path);
    self.allocator.free(edited.bytes);
    self.allocator.destroy(edited);
}

/// An animator of one state, `spin`, for the tests of what holds animator edits: this store's, the
/// history's and the document's.
pub const testing = if (builtin.is_test) struct {
    pub const source = test_source;
    pub const handle = test_handle;

    /// A store holding `source` as `handle`. Its `inner` is never reached by an animator's own calls.
    pub fn edits(allocator: std.mem.Allocator) !AnimatorEdits {
        var held = AnimatorEdits.init(allocator, undefined);
        errdefer held.deinit();
        try held.seed(handle, "/nowhere/spinner.json", source);
        return held;
    }
} else @compileError("AnimatorEdits.testing is for test builds");

const test_source =
    \\{
    \\  "format": "egg9.animator",
    \\  "version": 1,
    \\  "states": [
    \\    {
    \\      "name": "spin",
    \\      "speed": 1,
    \\      "directions": []
    \\    }
    \\  ],
    \\  "parameters": [],
    \\  "transitions": [],
    \\  "facing": ""
    \\}
;

const test_handle: Handle = .fromInt(0x3c1d7a52_9e04_4b6f_8a21_5d0c9e7f1b46);

fn testEdits() !AnimatorEdits {
    return testing.edits(std.testing.allocator);
}

test "an animator left alone is served as its source, byte for byte" {
    var edits = try testEdits();
    defer edits.deinit();
    const edited = edits.get(test_handle).?;
    try std.testing.expect(!edited.isModified());
    try std.testing.expectEqualStrings(test_source, try edited.serve(std.testing.allocator));
}

test "an edit makes it modified, until saved, and is what is served" {
    var edits = try testEdits();
    defer edits.deinit();
    const edited = edits.get(test_handle).?;
    _ = try edited.serve(std.testing.allocator);
    edited.animator.states.slice()[0].speed = 2;
    edited.touch();
    try std.testing.expect(edited.isModified());
    const read = try engine.scene2d.parseAnimator(std.testing.allocator, try edited.serve(std.testing.allocator), null);
    try std.testing.expectEqual(@as(f32, 2), read.states.constSlice()[0].speed);
    edited.markSaved();
    try std.testing.expect(!edited.isModified());
}

test "every change bumps the revision: a touch, a set and a re-read" {
    var edits = try testEdits();
    defer edits.deinit();
    var last = edits.revision(test_handle);
    edits.get(test_handle).?.touch();
    try std.testing.expect(edits.revision(test_handle) != last);
    last = edits.revision(test_handle);
    edits.set(test_handle, .{});
    try std.testing.expect(edits.revision(test_handle) != last);
    last = edits.revision(test_handle);
    try edits.seed(test_handle, "/nowhere/spinner.json", test_source);
    try std.testing.expect(edits.revision(test_handle) != last);
}

test "a re-read keeps the animator where it was, as its file says" {
    var edits = try testEdits();
    defer edits.deinit();
    const before = &edits.get(test_handle).?.animator;
    edits.set(test_handle, .{});
    try edits.seed(test_handle, "/nowhere/spinner.json", test_source);
    try std.testing.expectEqual(before, &edits.get(test_handle).?.animator);
    try std.testing.expectEqual(@as(usize, 1), before.states.len);
}

test "a source that is no animator changes nothing" {
    var edits = try testEdits();
    defer edits.deinit();
    const edited = edits.get(test_handle).?;
    edited.animator.states.slice()[0].speed = 7;
    edited.touch();
    const before = edited.revision;
    {
        // Not read is a warning.
        const log_level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = log_level;
        try std.testing.expectError(error.AnimatorFileUnrecognized, edits.seed(test_handle, "/nowhere/spinner.json", "{\"format\": \"egg9.scene2d\", \"version\": 2}"));
    }
    // The edit is still there, and still unsaved.
    try std.testing.expectEqual(@as(f32, 7), edits.get(test_handle).?.animator.states.constSlice()[0].speed);
    try std.testing.expectEqual(before, edits.get(test_handle).?.revision);
    try std.testing.expect(edits.get(test_handle).?.isModified());
}

/// What `inner` serves of an animator: `file` while `is_loaded`, with loads and unloads counted. Every
/// other entry is unreachable — the subject is which calls `AnimatorEdits.assets` answers itself and
/// which it passes on.
const FakeAssets = struct {
    is_loaded: bool = true,
    loads: u32 = 0,
    unloads: u32 = 0,

    const file = "the file";

    fn assets(self: *FakeAssets) Assets {
        return .{ .ctx = self, .vtab = &vtab };
    }

    const vtab = assets_overlay.fake(struct {
        pub fn animatorBytes(ctx: *anyopaque, _: Handle) ?[]const u8 {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            return if (self.is_loaded) file else null;
        }
        pub fn loadAnimator(ctx: *anyopaque, _: Handle) !void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.loads += 1;
        }
        pub fn unload(ctx: *anyopaque, _: engine.asset.Handle) void {
            const self: *FakeAssets = @ptrCast(@alignCast(ctx));
            self.unloads += 1;
        }
    });
};

test "the served assets answer an edited animator from the edits, and pass everything else on" {
    var inner: FakeAssets = .{};
    var edits = try testEdits();
    defer edits.deinit();
    edits.inner = inner.assets();
    const passed = edits.assets();
    const other: Handle = .fromInt(0x00000000_0000_4000_8000_0000000000ee);

    edits.set(test_handle, .{});
    const bytes = passed.animatorBytes(test_handle).?;
    try std.testing.expectEqual(@as(usize, 0), (try engine.scene2d.parseAnimator(std.testing.allocator, bytes, null)).states.len);
    try std.testing.expectEqualStrings(FakeAssets.file, passed.animatorBytes(other).?);
    // Not loaded is not loaded, edits or no.
    inner.is_loaded = false;
    try std.testing.expectEqual(@as(?[]const u8, null), passed.animatorBytes(test_handle));
    // Loads and unloads are `inner`'s to count.
    try passed.loadAnimator(test_handle);
    passed.unload(.{ .animator = test_handle });
    try std.testing.expectEqual(@as(u32, 1), inner.loads);
    try std.testing.expectEqual(@as(u32, 1), inner.unloads);
}
