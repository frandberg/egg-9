//! What the editor keeps of how a scene or a prefab is authored that its game never reads: so far,
//! which entities' bodies are fitted to what they draw — a 2D scene's shape or sprite, a 3D scene's mesh
//! (`fitting.zig`). A file of its own
//! beside the document's, `<stem>.editor.json` — `{"format":"egg9.editor","version":1,
//! "fitted_bodies":[{"entity","to"}]}` — committed with it, read with it and saved after it, and kept
//! in step with its entities (`editor/CLAUDE.md`, fitted bodies).
//!
//! A value the history snapshots and diffs as it does the collections (`History`): `clone` and `eql`.

const std = @import("std");
const engine = @import("egg-9");
const asset = @import("asset");

const utils = @import("utils");
const Status = @import("../ui/Status.zig");

const EntityUuid = engine.asset.EntityUuid;
const log = std.log.scoped(.editor);

const Authoring = @This();

/// The `"format"` the file carries.
pub const format_name = "egg9.editor";
pub const format_version = 1;

/// What a body is fitted to: its entity's shape or sprite, in 2D, or its entity's mesh, in 3D.
pub const Fit = enum { shape, sprite, mesh };

/// One fitted body: its entity — as selected and drawn, an instance's entity by its derived uuid — and
/// what it is fitted to.
pub const FittedBody = struct {
    entity: EntityUuid,
    to: Fit,
};

allocator: std.mem.Allocator,
/// Each fitted body once, in uuid order: the file's order, so an unchanged save is byte-identical.
fitted: std.ArrayList(FittedBody) = .empty,

/// What the editor kept of how the scene or prefab at `scene_path` is authored, from the file beside it
/// (`findPath`): nothing for one with no such file, and nothing, with a warning, for a file that cannot
/// be read or parsed — which the next save then writes over.
pub fn load(allocator: std.mem.Allocator, io: std.Io, scene_path: []const u8) std.mem.Allocator.Error!Authoring {
    const path = try findPath(allocator, scene_path);
    defer allocator.free(path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(asset.max_source_bytes)) catch |err| switch (err) {
        error.FileNotFound => return .init(allocator),
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("{s}: cannot read it ({t}); nothing is fitted until it is saved", .{ path, err });
            return .init(allocator);
        },
    };
    defer allocator.free(bytes);
    return parse(allocator, bytes) catch |err| switch (err) {
        error.OutOfMemory => |e| e,
        else => {
            log.warn("{s}: {t}; nothing is fitted until it is saved", .{ path, err });
            return .init(allocator);
        },
    };
}

/// This authoring to its file beside the scene or prefab at `scene_path`: written while it holds
/// anything, or once it has a file, and never made empty. Whether the save may go on; the reason in
/// `status` when not.
pub fn save(self: *const Authoring, io: std.Io, status: *Status, scene_path: []const u8) std.mem.Allocator.Error!bool {
    const path = try findPath(self.allocator, scene_path);
    defer self.allocator.free(path);
    if (self.isEmpty()) {
        std.Io.Dir.cwd().access(io, path, .{}) catch return true;
    }
    var out: std.Io.Writer.Allocating = .init(self.allocator);
    defer out.deinit();
    // Written into memory: a write that fails is out of memory.
    self.write(&out.writer) catch return error.OutOfMemory;
    utils.file.writeAtomically(io, path, out.written()) catch |err| {
        status.set("save failed: {s}: {t}", .{ std.fs.path.basename(path), err });
        return false;
    };
    return true;
}

/// Where a scene's or prefab's authoring file goes, beside it: `scenes/level.json` →
/// `scenes/level.editor.json`. Owned by `allocator`.
fn findPath(allocator: std.mem.Allocator, scene_path: []const u8) std.mem.Allocator.Error![]u8 {
    const stem = if (std.mem.endsWith(u8, scene_path, ".json")) scene_path[0 .. scene_path.len - ".json".len] else scene_path;
    return std.fmt.allocPrint(allocator, "{s}.editor.json", .{stem});
}

pub fn init(allocator: std.mem.Allocator) Authoring {
    return .{ .allocator = allocator };
}

pub fn deinit(self: *Authoring) void {
    self.fitted.deinit(self.allocator);
}

/// A copy owning its own list, in `allocator`.
pub fn clone(self: *const Authoring, allocator: std.mem.Allocator) std.mem.Allocator.Error!Authoring {
    return .{ .allocator = allocator, .fitted = try self.fitted.clone(allocator) };
}

/// Whether `a` and `b` fit the same bodies to the same things.
pub fn eql(a: *const Authoring, b: *const Authoring) bool {
    if (a.fitted.items.len != b.fitted.items.len) return false;
    for (a.fitted.items, b.fitted.items) |one, other| {
        if (!one.entity.eql(other.entity) or one.to != other.to) return false;
    }
    return true;
}

pub fn isEmpty(self: *const Authoring) bool {
    return self.fitted.items.len == 0;
}

/// What `entity`'s body is fitted to, if it is.
pub fn findFit(self: *const Authoring, entity: EntityUuid) ?Fit {
    const index = self.search(entity);
    if (index < self.fitted.items.len and self.fitted.items[index].entity.eql(entity)) return self.fitted.items[index].to;
    return null;
}

/// `entity`'s body fitted to `fit`, or to nothing for `null`.
pub fn setFit(self: *Authoring, entity: EntityUuid, fit: ?Fit) std.mem.Allocator.Error!void {
    const index = self.search(entity);
    const present = index < self.fitted.items.len and self.fitted.items[index].entity.eql(entity);
    if (fit) |to| {
        if (present) {
            self.fitted.items[index].to = to;
        } else try self.fitted.insert(self.allocator, index, .{ .entity = entity, .to = to });
    } else if (present) _ = self.fitted.orderedRemove(index);
}

/// `entities` fitted to nothing: what deleting them does.
pub fn removeEntities(self: *Authoring, entities: []const EntityUuid) void {
    for (entities) |entity| self.setFit(entity, null) catch unreachable;
}

/// Each of `copies` fitted as its original — `originals`, one for one — is: a duplicate of a fitted
/// crate is a fitted crate. An original fitted to nothing fits its copy to nothing.
pub fn joinCopies(self: *Authoring, originals: []const EntityUuid, copies: []const EntityUuid) std.mem.Allocator.Error!void {
    for (originals, copies) |original, copy| {
        if (self.findFit(original)) |fit| try self.setFit(copy, fit);
    }
}

/// The index `entity` is at, or would be put at, in `fitted`.
fn search(self: *const Authoring, entity: EntityUuid) usize {
    return std.sort.lowerBound(FittedBody, self.fitted.items, entity, struct {
        fn order(key: EntityUuid, item: FittedBody) std.math.Order {
            return std.math.order(key.value, item.entity.value);
        }
    }.order);
}

/// What `parse` fails with: the JSON, and a file of another format or version.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ EditorFileUnrecognized, EditorVersionUnsupported };

/// The file `bytes` holds, its list owned by `allocator`. Its envelope is checked by name
/// (`error.EditorFileUnrecognized`, `error.EditorVersionUnsupported`) and its shape by `std.json`; an entity
/// listed twice keeps its last fit.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Authoring {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), bytes, .{});
    _ = asset.envelope.checkEnvelope(root, format_name, format_version) catch |err| return switch (err) {
        error.OtherFormat => error.EditorFileUnrecognized,
        error.VersionUnsupported => error.EditorVersionUnsupported,
    };
    const File = struct { fitted_bodies: []const FittedBody = &.{} };
    const file = try std.json.parseFromValueLeaky(File, arena.allocator(), root, .{ .ignore_unknown_fields = true });
    var authoring: Authoring = .init(allocator);
    errdefer authoring.deinit();
    for (file.fitted_bodies) |fitted| try authoring.setFit(fitted.entity, fitted.to);
    return authoring;
}

/// The file, in the shape `parse` reads, one fitted body per line — so fitting or freeing one is a
/// one-line diff. Does not flush.
pub fn write(self: *const Authoring, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("{{\n  \"format\": \"{s}\",\n  \"version\": {d},\n  \"fitted_bodies\": [", .{ format_name, format_version });
    for (self.fitted.items, 0..) |fitted, index| {
        var text: [36]u8 = undefined;
        try writer.print("{s}\n    {{ \"entity\": \"{s}\", \"to\": \"{t}\" }}", .{ if (index == 0) "" else ",", fitted.entity.toString(&text), fitted.to });
    }
    try writer.writeAll(if (self.fitted.items.len == 0) "]\n}\n" else "\n  ]\n}\n");
}

const crate: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000002);
const player: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000001);
const crate_copy: EntityUuid = .fromInt(0x00000000_0000_4000_8000_000000000003);

const test_file =
    \\{
    \\  "format": "egg9.editor",
    \\  "version": 1,
    \\  "fitted_bodies": [
    \\    { "entity": "00000000-0000-4000-8000-000000000001", "to": "sprite" },
    \\    { "entity": "00000000-0000-4000-8000-000000000002", "to": "shape" }
    \\  ]
    \\}
    \\
;

test "fitted bodies are kept in uuid order, so the file is written back to the same bytes" {
    var authoring: Authoring = .init(std.testing.allocator);
    defer authoring.deinit();
    // Set out of order: the file is in uuid order whatever order the fits were made in.
    try authoring.setFit(crate, .shape);
    try authoring.setFit(player, .sprite);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try authoring.write(&out.writer);
    try std.testing.expectEqualStrings(test_file, out.written());

    var read = try parse(std.testing.allocator, out.written());
    defer read.deinit();
    try std.testing.expect(read.eql(&authoring));
    try std.testing.expectEqual(@as(?Fit, .sprite), read.findFit(player));
    try std.testing.expectEqual(@as(?Fit, .shape), read.findFit(crate));
}

test "a file of no fitted bodies writes and reads back, and another format or version is refused" {
    var empty: Authoring = .init(std.testing.allocator);
    defer empty.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try empty.write(&out.writer);
    var read = try parse(std.testing.allocator, out.written());
    defer read.deinit();
    try std.testing.expect(read.isEmpty());

    try std.testing.expectError(error.EditorFileUnrecognized, parse(std.testing.allocator, "{\"format\":\"egg9.collections\",\"version\":1}"));
    try std.testing.expectError(error.EditorVersionUnsupported, parse(std.testing.allocator, "{\"format\":\"egg9.editor\",\"version\":2}"));
}

test "a fit is changed and freed in place, a deleted entity is fitted to nothing, and a copy is fitted as its original" {
    var authoring: Authoring = .init(std.testing.allocator);
    defer authoring.deinit();
    try authoring.setFit(player, .sprite);
    try authoring.setFit(crate, .shape);
    try authoring.setFit(player, .shape);
    try std.testing.expectEqual(@as(?Fit, .shape), authoring.findFit(player));
    try std.testing.expectEqual(@as(usize, 2), authoring.fitted.items.len);

    var before = try authoring.clone(std.testing.allocator);
    defer before.deinit();
    try authoring.joinCopies(&.{ crate, player }, &.{ crate_copy, .fromInt(0x00000000_0000_4000_8000_000000000004) });
    try std.testing.expectEqual(@as(?Fit, .shape), authoring.findFit(crate_copy));
    try std.testing.expect(!authoring.eql(&before));

    authoring.removeEntities(&.{ crate, crate_copy });
    try std.testing.expectEqual(@as(?Fit, null), authoring.findFit(crate));
    try std.testing.expectEqual(@as(?Fit, null), authoring.findFit(crate_copy));
    try authoring.setFit(player, null);
    try std.testing.expectEqual(@as(?Fit, null), authoring.findFit(player));
}
