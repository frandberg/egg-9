//! The generated, runtime-loadable index: which artifact file backs which asset uuid.
//!
//! Derived entirely from a `Registry` — never hand-authored. Where `registry.json` describes
//! *source* assets, `manifest.json` describes the *artifacts* built from them, and is the only
//! asset file a shipped build needs.
//!
//! Same derive-everything contract as `registry.zig`: field names are the JSON keys, `std.json`
//! reflects over the struct in both directions, and there is no hand-written serialization.

const std = @import("std");
const types = @import("types.zig");
const Registry = @import("registry.zig");

const Manifest = @This();

/// One resolved asset. `source_path` is optional because a stripped manifest (for a shipped build
/// that doesn't install the source tree) omits it entirely rather than emitting `null` — see
/// `write`.
pub const Entry = struct {
    name: []const u8,
    uuid: types.Uuid,
    source_path: ?[]const u8 = null,
    artifact_path: []const u8,
    metadata: types.MetaData,

    pub fn kind(self: Entry) types.Kind {
        return std.meta.activeTag(self.metadata);
    }

    pub fn handle(self: Entry) types.Handle {
        return types.Handle.fromUuid(self.kind(), self.uuid);
    }
};

pub const Options = struct {
    /// Omit `source_path` from every entry — for builds that ship artifacts without their sources.
    strip_source: bool = false,
};

entries: std.ArrayList(Entry) = .empty,

/// Artifact paths are allocated with `allocator`; every other string is borrowed from `registry`,
/// so the manifest must not outlive it. Pass an arena.
pub fn fromRegistry(allocator: std.mem.Allocator, registry: Registry, options: Options) !Manifest {
    var entries: std.ArrayList(Entry) = .empty;
    errdefer entries.deinit(allocator);
    try entries.ensureTotalCapacityPrecise(allocator, registry.entries.items.len);

    for (registry.entries.items) |entry| {
        entries.appendAssumeCapacity(.{
            .name = entry.name,
            .uuid = entry.uuid,
            .source_path = if (options.strip_source) null else entry.source_path,
            .artifact_path = try artifactPath(allocator, entry.kind(), entry.source_path),
            .metadata = entry.metadata,
        });
    }

    // Stable output regardless of registry order, so a manifest only changes when its content does.
    std.mem.sort(Entry, entries.items, {}, lessThanArtifactPath);

    return .{ .entries = entries };
}

fn lessThanArtifactPath(_: void, lhs: Entry, rhs: Entry) bool {
    return std.mem.order(u8, lhs.artifact_path, rhs.artifact_path) == .lt;
}

/// Every string in the returned manifest is owned by `allocator` — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Manifest {
    const parsed = try std.json.parseFromSliceLeaky([]Entry, allocator, bytes, .{});
    return .{ .entries = .fromOwnedSlice(parsed) };
}

/// `emit_null_optional_fields = false` is what makes a stripped manifest omit `source_path`
/// entirely instead of writing `"source_path": null`.
pub fn write(self: Manifest, writer: *std.Io.Writer) !void {
    try std.json.Stringify.value(
        self.entries.items,
        .{ .whitespace = .indent_2, .emit_null_optional_fields = false },
        writer,
    );
}

pub fn deinit(self: *Manifest, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = undefined;
}

pub fn find(self: *const Manifest, uuid: types.Uuid) ?*Entry {
    for (self.entries.items) |*entry| {
        if (entry.uuid.eql(uuid)) return entry;
    }
    return null;
}

pub fn findByName(self: *const Manifest, name: []const u8) ?*Entry {
    for (self.entries.items) |*entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    return null;
}

/// Where a source asset's built artifact lives, relative to the artifact root.
///
/// The single definition of the artifact layout. The build graph calls this too (it can, because
/// this module is pure `std`), so the paths written into `manifest.json` and the paths the build
/// actually writes files to cannot drift apart.
pub fn artifactPath(allocator: std.mem.Allocator, kind: types.Kind, source_path: []const u8) ![]u8 {
    const basename = std.fs.path.basename(source_path);
    return switch (kind) {
        .shader => shaderArtifactPath(allocator, basename),
        .texture => textureArtifactPath(allocator, basename),
    };
}

pub fn shaderArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    if (std.mem.endsWith(u8, basename, ".spv")) {
        return std.fs.path.join(allocator, &.{ "shaders", basename });
    }

    const artifact_name = try std.fmt.allocPrint(allocator, "{s}.spv", .{basename});
    defer allocator.free(artifact_name);
    return std.fs.path.join(allocator, &.{ "shaders", artifact_name });
}

pub fn textureArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "textures", basename });
}

const test_registry_json =
    \\[
    \\  {
    \\    "name": "test_texture",
    \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
    \\    "source_path": "textures/test_texture.png",
    \\    "metadata": { "texture": { "color_space": "linear", "usage": "color" } }
    \\  },
    \\  {
    \\    "name": "triangle_vert",
    \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
    \\    "source_path": "shaders/triangle.vert",
    \\    "metadata": { "shader": { "stage": "vertex", "entry_point": "main" } }
    \\  }
    \\]
;

test "artifact paths follow the shaders/textures scheme" {
    const allocator = std.testing.allocator;

    const vert = try artifactPath(allocator, .shader, "shaders/triangle.vert");
    defer allocator.free(vert);
    try std.testing.expectEqualStrings("shaders/triangle.vert.spv", vert);

    const png = try artifactPath(allocator, .texture, "textures/test_texture.png");
    defer allocator.free(png);
    try std.testing.expectEqualStrings("textures/test_texture.png", png);

    // Already-compiled sources don't get a second .spv.
    const spv = try artifactPath(allocator, .shader, "some/dir/prebuilt.spv");
    defer allocator.free(spv);
    try std.testing.expectEqualStrings("shaders/prebuilt.spv", spv);

    // Only the basename matters — nested source dirs collapse.
    const nested = try artifactPath(allocator, .texture, "a/b/c/deep.png");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("textures/deep.png", nested);
}

// Mirrors the registry's round-trip test: proves the Zig declaration and the on-disk shape agree,
// and fails if a field is renamed or reordered on one side only.
test "manifest round-trips through json byte-for-byte" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, .{});

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try manifest.write(&out.writer);

    // Sorted by artifact_path, so shaders/ precedes textures/ regardless of registry order.
    try std.testing.expectEqualStrings(
        \\[
        \\  {
        \\    "name": "triangle_vert",
        \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\    "source_path": "shaders/triangle.vert",
        \\    "artifact_path": "shaders/triangle.vert.spv",
        \\    "metadata": {
        \\      "shader": {
        \\        "stage": "vertex",
        \\        "entry_point": "main"
        \\      }
        \\    }
        \\  },
        \\  {
        \\    "name": "test_texture",
        \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\    "source_path": "textures/test_texture.png",
        \\    "artifact_path": "textures/test_texture.png",
        \\    "metadata": {
        \\      "texture": {
        \\        "color_space": "linear",
        \\        "usage": "color"
        \\      }
        \\    }
        \\  }
        \\]
    , out.written());

    const reparsed = try Manifest.parse(arena.allocator(), out.written());
    try std.testing.expectEqual(@as(usize, 2), reparsed.entries.items.len);
    try std.testing.expectEqualStrings("shaders/triangle.vert", reparsed.entries.items[0].source_path.?);
}

test "stripped manifest omits source_path entirely" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, .{ .strip_source = true });

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try manifest.write(&out.writer);

    // Omitted, not emitted as null — that's what emit_null_optional_fields = false buys.
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "source_path") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "artifact_path") != null);

    const reparsed = try Manifest.parse(arena.allocator(), out.written());
    try std.testing.expect(reparsed.entries.items[0].source_path == null);
}

test "manifest lookups resolve by uuid and name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, .{});

    const uuid = try types.Uuid.parse("5c2744fa-966e-4b3f-8b59-897b7f30f16c");
    const entry = manifest.find(uuid) orelse return error.AssetNotFound;
    try std.testing.expectEqualStrings("triangle_vert", entry.name);
    try std.testing.expectEqualStrings("shaders/triangle.vert.spv", entry.artifact_path);
    try std.testing.expectEqual(types.Kind.shader, entry.kind());
    try std.testing.expectEqual(types.Kind.shader, entry.handle().kind());

    try std.testing.expect(manifest.findByName("test_texture") != null);
    try std.testing.expect(manifest.findByName("nope") == null);
}
