//! What the editor adds to the game's registry: a scene made new, a selection saved as a prefab, a
//! file imported. Through the registry tool's one write path (`registry_ops`, `src/tools/asset_registry/`)
//! — the same calls `zig build asset-reg -- add` makes, so a name is checked, a uuid minted and the file
//! written exactly as the command line does — never a second writer of `registry.json`.
//!
//! **A failure is a sentence, never the end of the editor**: the operations return an error and say
//! why (`registry_ops.Problem`), which goes to the status line.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");
const ops = @import("registry_ops");
const Document = @import("../document/Document.zig");
const Status = @import("../ui/Status.zig");

const Scene = engine.scene.Scene;

/// The directory the source paths of the registry at `registry_path` are relative to.
pub fn directory(registry_path: []const u8) []const u8 {
    return std.fs.path.dirname(registry_path) orelse ".";
}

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

/// `scene` written as a scene file at `source_path`, relative to the directory of the registry at
/// `registry_path` — a file that is already there is refused, never overwritten. Its directory is made
/// if it is missing.
pub fn writeNewScene(allocator: std.mem.Allocator, io: std.Io, registry_path: []const u8, source_path: []const u8, scene: *const Scene) !void {
    const path = try std.fs.path.join(allocator, &.{ directory(registry_path), source_path });
    defer allocator.free(path);
    if (std.Io.Dir.cwd().access(io, path, .{})) |_| return error.PathAlreadyExists else |_| {}
    if (std.fs.path.dirname(path)) |parent| try std.Io.Dir.cwd().createDirPath(io, parent);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try scene.save(&out.writer, null);
    try Document.writeAtomically(io, path, out.written());
}

/// `name` as the stem of a file name: what a person types, kept to letters, digits, `_` and `-`, with
/// anything else made `_`. Empty when nothing is left.
pub fn fileStem(buffer: []u8, name: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, name, " ");
    const length = @min(trimmed.len, buffer.len);
    for (trimmed[0..length], buffer[0..length]) |char, *out| {
        out.* = if (std.ascii.isAlphanumeric(char) or char == '_' or char == '-') char else '_';
    }
    return buffer[0..length];
}

test "a typed name becomes a file's stem: spaces and separators made safe" {
    var buffer: [32]u8 = undefined;
    try std.testing.expectEqualStrings("level_2", fileStem(&buffer, "level 2"));
    try std.testing.expectEqualStrings("a_b_c", fileStem(&buffer, " a/b.c "));
    try std.testing.expectEqualStrings("", fileStem(&buffer, "   "));
}
