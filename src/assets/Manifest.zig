//! The generated, runtime-loadable index: which artifact file backs which asset handle.
//!
//! Derived entirely from a `Registry` — never hand-authored. Where `registry.json` describes
//! *source* assets, `manifest.json` describes the *artifacts* built from them, and is the only
//! asset file a shipped build needs.
//!
//! It carries no *authoring* identity: `name` and `source_path` are the registry's, so neither
//! appears here, in Zig or on disk. Its metadata is the registry's `MetaData`, so a field only the
//! build reads — `shader.stage` — rides along (`src/assets/CLAUDE.md`).
//!
//! `Entry` is derived by `std.json`: field names are the JSON keys in both directions. The container
//! writes each entry's uuid, its map key, then the entry's fields by reflection.

const std = @import("std");
const format = @import("format/format.zig");
const handles = @import("handle.zig");
const Registry = @import("Registry.zig");

const Manifest = @This();

/// One resolved asset: its artifact's path and its metadata. No `uuid`: it is the key.
pub const Entry = struct {
    artifact_path: []const u8,
    metadata: format.MetaData,

    pub fn kind(self: Entry) format.Kind {
        return std.meta.activeTag(self.metadata);
    }
};

/// Keyed by the kind-tagged `Handle`, not a bare uuid: a hit on `.{ .texture = h }` can then only
/// be an entry whose metadata tag is `.texture`, because the key is derived *from* that tag when
/// the manifest is built. Wrong-kind lookups miss instead of needing a runtime check.
///
/// An array hash map, which keeps insertion order, so `write` is deterministic.
entries: std.AutoArrayHashMapUnmanaged(handles.Handle, Entry) = .empty,

/// Artifact paths are allocated with `allocator`; everything else is borrowed from `registry`, so
/// the manifest must not outlive it. Pass an arena.
///
/// `artifact_root` prefixes every path. `null` — the packaged case — leaves them relative, to be
/// resolved against the installed asset directory at startup. A default build passes the absolute
/// build-cache directory instead, because it installs this manifest *without* copying the
/// artifacts next to it: there is nothing for a relative path to be relative to.
///
/// Entries are sorted by artifact path, whatever the registry's order, so a manifest changes only
/// when its content does; a common prefix leaves that order as it is.
pub fn fromRegistry(
    allocator: std.mem.Allocator,
    registry: Registry,
    artifact_root: ?[]const u8,
) std.mem.Allocator.Error!Manifest {
    var entries: std.AutoArrayHashMapUnmanaged(handles.Handle, Entry) = .empty;
    errdefer entries.deinit(allocator);
    try entries.ensureTotalCapacity(allocator, @intCast(registry.entries.items.len));

    for (registry.entries.items) |entry| {
        const relative = try format.makeArtifactPath(allocator, entry.kind(), entry.source_path);
        var metadata = entry.metadata;
        // A scene's collections file is authoring data, a source path the build and an editor read:
        // it stays in the registry.
        switch (metadata) {
            .scene => |*scene| scene.collections = null,
            else => {},
        }
        entries.putAssumeCapacity(entry.handle(), .{
            .artifact_path = if (artifact_root) |root|
                try std.fs.path.join(allocator, &.{ root, relative })
            else
                relative,
            .metadata = metadata,
        });
    }

    const Sort = struct {
        entries: *std.AutoArrayHashMapUnmanaged(handles.Handle, Entry),
        pub fn lessThan(self: @This(), a: usize, b: usize) bool {
            const values = self.entries.values();
            return std.mem.order(u8, values[a].artifact_path, values[b].artifact_path) == .lt;
        }
    };
    entries.sort(Sort{ .entries = &entries });

    return .{ .entries = entries };
}

/// Every string in the returned manifest is owned by `allocator` — pass an arena.
/// `error.ManifestEntryInvalid` for an element that is not an object or has no uuid,
/// `AssetUuidTaken` for a uuid named twice.
///
/// `ignore_unknown_fields` is what lets each element carry the `uuid` key that `Entry` does not
/// have; it also means a stale manifest with `name`/`source_path` still parses.
/// What `parse` fails with: the JSON, an entry that is not one, and one uuid named twice.
pub const ParseError = std.json.ParseError(std.json.Scanner) || std.json.ParseFromValueError || error{ ManifestEntryInvalid, AssetUuidTaken };

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Manifest {
    const values = try std.json.parseFromSliceLeaky([]std.json.Value, allocator, bytes, .{});

    var entries: std.AutoArrayHashMapUnmanaged(handles.Handle, Entry) = .empty;
    errdefer entries.deinit(allocator);
    try entries.ensureTotalCapacity(allocator, @intCast(values.len));

    for (values) |value| {
        const object = switch (value) {
            .object => |object| object,
            else => return error.ManifestEntryInvalid,
        };
        const uuid_value = object.get("uuid") orelse return error.ManifestEntryInvalid;
        const uuid = try handles.Uuid.jsonParseFromValue(allocator, uuid_value, .{});

        const entry = try std.json.parseFromValueLeaky(Entry, allocator, value, .{
            .ignore_unknown_fields = true,
        });
        entries.putAssumeCapacity(handles.Handle.fromUuid(entry.kind(), uuid), entry);
    }

    // A duplicate uuid overwrote its first entry above, leaving the map shorter than the file.
    // Unreachable from a generated manifest, which is why it is an error rather than swallowed.
    if (entries.count() != values.len) return error.AssetUuidTaken;

    return .{ .entries = entries };
}

/// Writes each entry's uuid from its key, then every `Entry` field by reflection, so the on-disk
/// shape tracks the struct. Unset optionals are left out, as `Registry.write` leaves them.
pub fn write(self: Manifest, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var stringify: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2, .emit_null_optional_fields = false } };

    try stringify.beginArray();
    for (self.entries.keys(), self.entries.values()) |handle, entry| {
        try stringify.beginObject();
        try stringify.objectField("uuid");
        try stringify.write(handle.uuid());
        inline for (comptime std.meta.fieldNames(Entry)) |field_name| {
            try stringify.objectField(field_name);
            try stringify.write(@field(entry, field_name));
        }
        try stringify.endObject();
    }
    try stringify.endArray();
}

pub fn deinit(self: *Manifest, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = undefined;
}

pub fn get(self: *const Manifest, handle: handles.Handle) ?*Entry {
    return self.entries.getPtr(handle);
}

const test_registry_json =
    \\[
    \\  {
    \\    "name": "test_texture",
    \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
    \\    "source_path": "textures/test_texture.png",
    \\    "metadata": { "texture": { "color_space": "linear" } }
    \\  },
    \\  {
    \\    "name": "triangle_vert",
    \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
    \\    "source_path": "shaders/triangle.vert",
    \\    "metadata": { "shader": { "stage": "vertex", "entry_point": "main" } }
    \\  }
    \\]
;

// Fails when the Zig declaration and the on-disk shape disagree: a field renamed or reordered on one
// side only.
test "manifest round-trips through json byte-for-byte" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, null);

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
        \\    "artifact_path": "textures/test_texture.png.texture",
        \\    "metadata": {
        \\      "texture": {
        \\        "color_space": "linear",
        \\        "pixels_per_unit": 100,
        \\        "filter": "linear",
        \\        "mipmaps": true,
        \\        "compression": "bc7"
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

test "an artifact root prefixes every path without disturbing the order" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const relative = try Manifest.fromRegistry(arena.allocator(), registry, null);
    const rooted = try Manifest.fromRegistry(arena.allocator(), registry, "/cache/o/abc123");

    try std.testing.expectEqual(relative.entries.count(), rooted.entries.count());
    for (relative.entries.keys(), rooted.entries.keys()) |left, right| {
        try std.testing.expect(left.uuid().eql(right.uuid()));
    }

    for (rooted.entries.values()) |entry| {
        try std.testing.expect(std.fs.path.isAbsolute(entry.artifact_path));
    }
    try std.testing.expectEqualStrings(
        "/cache/o/abc123/shaders/triangle.vert.spv",
        rooted.entries.values()[0].artifact_path,
    );
}

test "the manifest carries nothing the runtime does not read" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, null);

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

    // Nor a scene's collections file, which only the build and an editor read.
    const with_collections = try Registry.parse(arena.allocator(),
        \\[{"name": "level", "uuid": "59872d1c-8aad-4abd-8757-748038857e51", "source_path": "scenes/level.json",
        \\  "metadata": {"scene": {"collections": "scenes/level.collections.json"}}}]
    );
    const shipped = try Manifest.fromRegistry(arena.allocator(), with_collections, null);
    var scene_out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer scene_out.deinit();
    try shipped.write(&scene_out.writer);
    try std.testing.expect(std.mem.indexOf(u8, scene_out.written(), "collections") == null);
}

test "a malformed manifest is rejected rather than silently collapsed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    // Two entries, one uuid: the second would overwrite the first and the count would disagree.
    try std.testing.expectError(error.AssetUuidTaken, Manifest.parse(arena.allocator(),
        \\[{"uuid": "59872d1c-8aad-4abd-8757-748038857e51", "artifact_path": "a",
        \\  "metadata": {"texture": {}}},
        \\ {"uuid": "59872d1c-8aad-4abd-8757-748038857e51", "artifact_path": "b",
        \\  "metadata": {"texture": {}}}]
    ));

    // An element that is not an object, and one with no uuid at all.
    try std.testing.expectError(error.ManifestEntryInvalid, Manifest.parse(arena.allocator(),
        \\["not an object"]
    ));
    try std.testing.expectError(error.ManifestEntryInvalid, Manifest.parse(arena.allocator(),
        \\[{"artifact_path": "a", "metadata": {"texture": {}}}]
    ));
}

test "the key carries the kind, so a wrong-kind lookup misses" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const registry = try Registry.parse(arena.allocator(), test_registry_json);
    const manifest = try Manifest.fromRegistry(arena.allocator(), registry, null);

    const texture_uuid = try handles.Uuid.parse("59872d1c-8aad-4abd-8757-748038857e51");

    const hit = manifest.get(.{ .texture = .fromInt(texture_uuid.value) }) orelse return error.AssetNotFound;
    try std.testing.expectEqualStrings("textures/test_texture.png.texture", hit.artifact_path);
    try std.testing.expectEqual(format.Kind.texture, hit.kind());

    // Same uuid, wrong kind: a miss rather than a hit needing a runtime check.
    try std.testing.expect(manifest.get(.{ .shader = .fromInt(texture_uuid.value) }) == null);
}
