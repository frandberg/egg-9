//! What the editor adds to the game's registry: a scene, a prefab, an animator or a rig made new, a selection saved as a
//! prefab, a file imported. Through the registry tool's one write path (`registry_ops`, `src/tools/asset_registry/`)
//! — the same calls `zig build asset-reg -- add` makes, so a name is checked, a uuid minted and the file
//! written exactly as the command line does — never a second writer of `registry.json`.
//!
//! **A failure is a sentence, never the end of the editor**: the operations return an error and say
//! why (`registry_ops.Problem`), which goes to the status line.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const ops = @import("registry_ops");
const utils = @import("utils");
const RegistryIndex = @import("RegistryIndex.zig");
const Status = @import("../ui/Status.zig");

const Scene2D = engine.scene2d.Scene2D;
const Animator = engine.animation.Animator;

/// Register the file at `source_path` — relative to the registry's directory — in the registry at
/// `registry_path`, as an asset of what `metadata` says, named `name` (or after its file). Its handle,
/// or `null` with the reason in `status`.
pub fn register(allocator: std.mem.Allocator, io: std.Io, status: *Status, registry_path: []const u8, name: ?[]const u8, source_path: []const u8, metadata: asset.MetaData) ?asset.Handle {
    // The operations allocate as a command does, for one run: an arena, freed with the answer copied.
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var problem: ops.Problem = .{};
    const ctx: ops.Context = .{
        .allocator = arena.allocator(),
        .io = io,
        .registry_path = registry_path,
        .problem = &problem,
    };
    const entry = ops.add(ctx, .{ .name = name, .source_path = source_path, .metadata = metadata }) catch |err| {
        if (problem.len > 0) status.set("cannot register {s}: {s}", .{ source_path, problem.text() }) else status.set("cannot register {s}: {t}", .{ source_path, err });
        return null;
    };
    status.set("registered {s} as {s}", .{ source_path, entry.name });
    return entry.handle();
}

/// The scene named `name` in the registry at `registry_path` given its collections file, at
/// `collections_path` relative to the registry's directory: what the first save of a scene with
/// collections records. Whether it was, the reason in `status` when not.
pub fn setSceneCollections(allocator: std.mem.Allocator, io: std.Io, status: *Status, registry_path: []const u8, name: []const u8, collections_path: []const u8) bool {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var problem: ops.Problem = .{};
    const ctx: ops.Context = .{
        .allocator = arena.allocator(),
        .io = io,
        .registry_path = registry_path,
        .problem = &problem,
    };
    _ = ops.set(ctx, name, .{ .metadata = .{ .scene = .{ .collections = collections_path } } }) catch |err| {
        if (problem.len > 0) status.set("cannot record {s}'s collections: {s}", .{ name, problem.text() }) else status.set("cannot record {s}'s collections: {t}", .{ name, err });
        return false;
    };
    return true;
}

/// What `createFile` makes, and what it writes: a 2D or a 3D scene or a prefab, each a scene file, an
/// animator or a rig, each under the directory of its kind (`directoryOf`).
pub const File = union(enum) {
    scene2d: *const Scene2D,
    scene3d: *const engine.scene3d.Scene3D,
    prefab: *const Scene2D,
    animator: *const Animator,
    rig: *const asset.Rig,

    /// Where a file of `kind` goes, under the registry's directory: a scene of either kind in
    /// `scenes/`, since both are the `scene` asset kind.
    fn directoryOf(kind: std.meta.Tag(File)) []const u8 {
        return switch (kind) {
            .scene2d, .scene3d => "scenes",
            .prefab => "prefabs",
            .animator => "animators",
            .rig => "rigs",
        };
    }

    /// What a file of `kind` is called in a sentence.
    fn nounOf(kind: std.meta.Tag(File)) []const u8 {
        return switch (kind) {
            .scene2d => "2D scene",
            .scene3d => "3D scene",
            .prefab => "prefab",
            .animator => "animator",
            .rig => "rig",
        };
    }
};

/// A file of the registry's made new: `file` written as `<kind>s/<stem>.json` beside the registry's
/// others — `stem` from `name` (`makeFileStem`), its slices in `source_buffer` — and registered under
/// the stem. `null` with the reason in `status` when no name is left, a file is already there (never
/// overwritten), or the write or the registration fails.
pub fn createFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    status: *Status,
    registry_index: *const RegistryIndex,
    registry_path: []const u8,
    source_buffer: []u8,
    file: File,
    name: []const u8,
) ?struct { handle: asset.Handle, source: []const u8, stem: []const u8 } {
    const kind = std.meta.activeTag(file);
    var stem_buffer: [64]u8 = undefined;
    const stem = makeFileStem(&stem_buffer, name);
    if (stem.len == 0) {
        status.set("a {s} needs a name", .{File.nounOf(kind)});
        return null;
    }
    const source = std.fmt.bufPrint(source_buffer, "{s}/{s}.json", .{ File.directoryOf(kind), stem }) catch {
        status.set("the name {s} is too long", .{stem});
        return null;
    };
    writeNewFile(allocator, io, registry_index, source, file) catch |err| {
        if (err == error.PathAlreadyExists) status.set("{s} is already there; pick another name", .{source}) else status.set("cannot write {s}: {t}", .{ source, err });
        return null;
    };
    const metadata: asset.MetaData = switch (kind) {
        .scene2d, .scene3d => .{ .scene = .{} },
        .prefab => .{ .prefab = .{} },
        .animator => .{ .animator = .{} },
        .rig => .{ .rig = .{} },
    };
    const handle = register(allocator, io, status, registry_path, stem, source, metadata) orelse return null;
    return .{ .handle = handle, .source = source, .stem = source[source.len - ".json".len - stem.len .. source.len - ".json".len] };
}

/// What `writeNewFile` fails with: a file already there, its directory made, what a scene's or an
/// animator's save refuses, writing it, and out of memory.
pub const WriteNewFileError = std.mem.Allocator.Error || std.Io.Dir.CreateDirPathError || utils.file.WriteAtomicallyError || error{ PathAlreadyExists, TagEmpty, InvalidUtf8, FloatNotFinite };

/// `file` written at `source_path`, as `registry_index`'s registry names a source — a file that is
/// already there is refused, never overwritten. Its directory is made if it is missing.
pub fn writeNewFile(allocator: std.mem.Allocator, io: std.Io, registry_index: *const RegistryIndex, source_path: []const u8, file: File) WriteNewFileError!void {
    const path = try registry_index.makeSourcePath(allocator, source_path);
    defer allocator.free(path);
    if (std.Io.Dir.cwd().access(io, path, .{})) |_| return error.PathAlreadyExists else |_| {}
    if (std.fs.path.dirname(path)) |parent| try std.Io.Dir.cwd().createDirPath(io, parent);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    const written = switch (file) {
        .scene2d, .prefab => |scene| scene.save(&out.writer, null),
        .scene3d => |scene| scene.save(&out.writer, null),
        .animator => |animator| engine.scene2d.saveAnimator(animator.*, &out.writer, null),
        .rig => |rig| rig.write(&out.writer),
    };
    written catch |err| switch (err) {
        // Written into memory: a write that fails is out of memory.
        error.WriteFailed => return error.OutOfMemory,
        else => |e| return e,
    };
    try utils.file.writeAtomically(io, path, out.written());
}

/// `name` as the stem of a file name: what a person types, kept to letters, digits, `_` and `-`, with
/// anything else made `_`. Empty when nothing is left.
pub fn makeFileStem(buffer: []u8, name: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, name, " ");
    const length = @min(trimmed.len, buffer.len);
    for (trimmed[0..length], buffer[0..length]) |char, *out| {
        out.* = if (std.ascii.isAlphanumeric(char) or char == '_' or char == '-') char else '_';
    }
    return buffer[0..length];
}

test "a typed name becomes a file's stem: spaces and separators made safe" {
    var buffer: [32]u8 = undefined;
    try std.testing.expectEqualStrings("level_2", makeFileStem(&buffer, "level 2"));
    try std.testing.expectEqualStrings("a_b_c", makeFileStem(&buffer, " a/b.c "));
    try std.testing.expectEqualStrings("", makeFileStem(&buffer, "   "));
}

test "a new file is refused where one already is, and the one there is left as it was" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(directory);
    var registry_index: RegistryIndex = try .parse(allocator, directory, "[]");
    defer registry_index.deinit();
    try tmp.dir.writeFile(io, .{ .sub_path = "taken.json", .data = "kept" });

    var scene: Scene2D = .init(allocator);
    defer scene.deinit();
    try std.testing.expectError(error.PathAlreadyExists, writeNewFile(allocator, io, &registry_index, "taken.json", .{ .scene2d = &scene }));
    const there = try tmp.dir.readFileAlloc(io, "taken.json", allocator, .limited(64));
    defer allocator.free(there);
    try std.testing.expectEqualStrings("kept", there);
}

test "a 3D scene made new is written under scenes/, a scene file of its kind" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try std.fs.path.join(allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer allocator.free(directory);
    var registry_index: RegistryIndex = try .parse(allocator, directory, "[]");
    defer registry_index.deinit();
    var scene: engine.scene3d.Scene3D = .init(allocator);
    defer scene.deinit();
    try std.testing.expectEqualStrings("scenes", File.directoryOf(.scene3d));
    try writeNewFile(allocator, io, &registry_index, "scenes/courtyard.json", .{ .scene3d = &scene });
    const written = try tmp.dir.readFileAlloc(io, "scenes/courtyard.json", allocator, .limited(1 << 10));
    defer allocator.free(written);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    try std.testing.expectEqual(asset.scene.Format.scene3d, try asset.scene.readFormat(arena.allocator(), written));
}
