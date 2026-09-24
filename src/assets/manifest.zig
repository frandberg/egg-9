//! The generated, runtime-loadable index: which artifact file backs which asset handle.
//!
//! Derived entirely from a `Registry` — never hand-authored. Where `registry.json` describes
//! *source* assets, `manifest.json` describes the *artifacts* built from them, and is the only
//! asset file a shipped build needs.
//!
//! It holds exactly what the runtime consumes and nothing else. `name` and `source_path` are
//! authoring concepts — a name exists so developers can write `asset_names.test_texture` instead of
//! a uuid, and that file is generated from the *registry* — so neither appears here, in Zig or on
//! disk.
//!
//! `Entry` is still fully derived by `std.json`: field names are the JSON keys in both directions.
//! Only the *container* hand-writes anything, to carry the uuid as a map key rather than a field —
//! and it does so reflectively over `Entry`'s fields, so adding one needs no serialization change.

const std = @import("std");
const types = @import("types.zig");
const Registry = @import("registry.zig");

const Manifest = @This();

/// One resolved asset. No `uuid`: it is the key. See the module comment for why there is no `name`
/// or `source_path` either.
pub const Entry = struct {
    artifact_path: []const u8,
    metadata: types.MetaData,

    pub fn kind(self: Entry) types.Kind {
        return std.meta.activeTag(self.metadata);
    }
};

/// Keyed by the kind-tagged `Handle`, not a bare uuid: a hit on `.{ .texture = h }` can then only
/// be an entry whose metadata tag is `.texture`, because the key is derived *from* that tag when
/// the manifest is built. Wrong-kind lookups miss instead of needing a runtime check.
///
/// `AutoArrayHashMap` rather than `AutoHashMap` — insertion order is preserved, so `write` stays
/// deterministic.
entries: std.AutoArrayHashMapUnmanaged(types.Handle, Entry) = .empty,

/// Artifact paths are allocated with `allocator`; everything else is borrowed from `registry`, so
/// the manifest must not outlive it. Pass an arena.
pub fn fromRegistry(allocator: std.mem.Allocator, registry: Registry) !Manifest {
    var entries: std.AutoArrayHashMapUnmanaged(types.Handle, Entry) = .empty;
    errdefer entries.deinit(allocator);
    try entries.ensureTotalCapacity(allocator, @intCast(registry.entries.items.len));

    for (registry.entries.items) |entry| {
        entries.putAssumeCapacity(entry.handle(), .{
            .artifact_path = try artifactPath(allocator, entry.kind(), entry.source_path),
            .metadata = entry.metadata,
        });
    }

    // Stable output regardless of registry order, so a manifest only changes when its content does.
    const Sort = struct {
        entries: *std.AutoArrayHashMapUnmanaged(types.Handle, Entry),
        pub fn lessThan(self: @This(), a: usize, b: usize) bool {
            const values = self.entries.values();
            return std.mem.order(u8, values[a].artifact_path, values[b].artifact_path) == .lt;
        }
    };
    entries.sort(Sort{ .entries = &entries });

    return .{ .entries = entries };
}

/// Every string in the returned manifest is owned by `allocator` — pass an arena.
///
/// `ignore_unknown_fields` is what lets each element carry the `uuid` key that `Entry` does not
/// have; it also means a stale manifest with `name`/`source_path` still parses.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Manifest {
    const values = try std.json.parseFromSliceLeaky([]std.json.Value, allocator, bytes, .{});

    var entries: std.AutoArrayHashMapUnmanaged(types.Handle, Entry) = .empty;
    errdefer entries.deinit(allocator);
    try entries.ensureTotalCapacity(allocator, @intCast(values.len));

    for (values) |value| {
        const object = switch (value) {
            .object => |object| object,
            else => return error.InvalidManifestEntry,
        };
        const uuid_value = object.get("uuid") orelse return error.InvalidManifestEntry;
        const uuid = try types.Uuid.jsonParseFromValue(allocator, uuid_value, .{});

        const entry = try std.json.parseFromValueLeaky(Entry, allocator, value, .{
            .ignore_unknown_fields = true,
        });
        entries.putAssumeCapacity(types.Handle.fromUuid(entry.kind(), uuid), entry);
    }

    return .{ .entries = entries };
}

/// Writes the uuid from the key, then every `Entry` field by reflection — so the on-disk shape
/// tracks the struct automatically and the two cannot disagree.
pub fn write(self: Manifest, writer: *std.Io.Writer) !void {
    var stringify: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };

    try stringify.beginArray();
    for (self.entries.keys(), self.entries.values()) |handle, entry| {
        try stringify.beginObject();
        try stringify.objectField("uuid");
        try stringify.write(handle.uuid());
        inline for (@typeInfo(Entry).@"struct".fields) |field| {
            try stringify.objectField(field.name);
            try stringify.write(@field(entry, field.name));
        }
        try stringify.endObject();
    }
    try stringify.endArray();
}

pub fn deinit(self: *Manifest, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = undefined;
}

pub fn get(self: *const Manifest, handle: types.Handle) ?*Entry {
    return self.entries.getPtr(handle);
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
        .atlas => atlasArtifactPath(allocator, basename),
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

/// The *layout* file. An atlas installs a second artifact — its page image — but that one is named
/// by `meta.image` inside the layout rather than derived here, so there is no second path scheme to
/// keep in step. The page sits beside the layout, which is where the loader looks for it.
pub fn atlasArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "atlases", basename });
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
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try manifest.write(&out.writer);

    // uuid first (it is the key), then Entry's fields in declaration order. Sorted by
    // artifact_path, so shaders/ precedes textures/ regardless of registry order.
    try std.testing.expectEqualStrings(
        \\[
        \\  {
        \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\    "artifact_path": "shaders/triangle.vert.spv",
        \\    "metadata": {
        \\      "shader": {
        \\        "stage": "vertex",
        \\        "entry_point": "main"
        \\      }
        \\    }
        \\  },
        \\  {
        \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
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

    // And back again, byte for byte.
    const reparsed = try Manifest.parse(arena.allocator(), out.written());
    var again: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer again.deinit();
    try reparsed.write(&again.writer);
    try std.testing.expectEqualStrings(out.written(), again.written());
}

test "the manifest carries nothing the runtime does not read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try manifest.write(&out.writer);

    // `name` and `source_path` are registry concepts; the registry above has both, and neither may
    // reach the manifest — in Zig or on disk.
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "name") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "source_path") == null);
    try std.testing.expect(!@hasField(Entry, "name"));
    try std.testing.expect(!@hasField(Entry, "source_path"));
    try std.testing.expect(!@hasField(Entry, "uuid"));
}

test "the key carries the kind, so a wrong-kind lookup misses" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry);

    const texture_uuid = try types.Uuid.parse("59872d1c-8aad-4abd-8757-748038857e51");

    const hit = manifest.get(.{ .texture = .fromInt(texture_uuid.value) }) orelse return error.AssetNotFound;
    try std.testing.expectEqualStrings("textures/test_texture.png", hit.artifact_path);
    try std.testing.expectEqual(types.Kind.texture, hit.kind());

    // Same uuid, wrong kind: a miss rather than a hit needing a runtime check.
    try std.testing.expect(manifest.get(.{ .shader = .fromInt(texture_uuid.value) }) == null);
}
