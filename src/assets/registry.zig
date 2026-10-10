//! The hand-authored, checked-into-git list of *source* assets.
//!
//! The registry describes what a project's assets are; it says nothing about the artifacts built
//! from them. Artifact paths are derived from `Entry.kind()` + `Entry.source_path` and belong to
//! the generated manifest.

const std = @import("std");
const format = @import("format/format.zig");
const handles = @import("handle.zig");

const shader = format.shader;
const texture = format.texture;

const Registry = @This();

/// One hand-authored source asset.
///
/// Field names are the JSON keys verbatim — `std.json` derives both directions from this
/// declaration, so there is no parallel `JsonEntry` to keep in sync and renaming a field renames
/// the key.
///
/// `kind` is not a field: it's the active tag of `metadata`, which makes a kind that disagrees
/// with its metadata unrepresentable rather than merely invalid.
pub const Entry = struct {
    name: []const u8,
    uuid: handles.Uuid,
    source_path: []const u8,
    metadata: format.MetaData,

    pub fn kind(self: Entry) format.Kind {
        return std.meta.activeTag(self.metadata);
    }

    pub fn handle(self: Entry) handles.Handle {
        return handles.Handle.fromUuid(self.kind(), self.uuid);
    }
};

/// In file order. A hash map would be a better lookup structure but its iteration order is
/// unspecified, so rewriting the registry would reshuffle `registry.json` and produce a noisy
/// diff on every tool invocation. Registries are small; lookups scan.
entries: std.ArrayList(Entry) = .empty,

/// Every string in the returned registry is owned by `allocator` and lives exactly as long as it
/// does — pass an arena.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !Registry {
    const parsed = try std.json.parseFromSliceLeaky([]Entry, allocator, bytes, .{});

    const registry: Registry = .{ .entries = .fromOwnedSlice(parsed) };
    try registry.validate();
    return registry;
}

/// Needs no allocator: `Uuid.jsonStringify` formats into a stack buffer.
pub fn write(self: Registry, writer: *std.Io.Writer) !void {
    try std.json.Stringify.value(self.entries.items, .{ .whitespace = .indent_2 }, writer);
}

/// Frees only the entry list. Entry strings belong to the allocator `parse` was given.
pub fn deinit(self: *Registry, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = undefined;
}

/// `*Registry`, not `*const`: the returned pointer is the write path. `asset_tool set` mutates the
/// entry through it, and a const receiver handing out `?*Entry` only compiled because
/// `ArrayList.items` makes the slice const and the elements not — a signature that said read-only
/// while the one real caller wrote through it.
pub fn find(self: *Registry, name: []const u8) ?*Entry {
    for (self.entries.items) |*entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    return null;
}

/// Private: `add`'s duplicate check is the only caller.
fn findByUuid(self: *Registry, uuid: handles.Uuid) ?*Entry {
    for (self.entries.items) |*entry| {
        if (entry.uuid.eql(uuid)) return entry;
    }
    return null;
}

/// `entry`'s strings must outlive the registry; `allocator` only grows the entry list.
pub fn add(self: *Registry, allocator: std.mem.Allocator, entry: Entry) !void {
    if (self.find(entry.name) != null) return error.DuplicateAssetName;
    if (self.findByUuid(entry.uuid) != null) return error.DuplicateAssetUuid;
    try self.entries.append(allocator, entry);
}

/// Returns whether an entry was removed. Ordered, so removing one entry doesn't move another.
pub fn remove(self: *Registry, name: []const u8) bool {
    for (self.entries.items, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.name, name)) {
            _ = self.entries.orderedRemove(index);
            return true;
        }
    }
    return false;
}

fn validate(self: *const Registry) !void {
    for (self.entries.items, 0..) |entry, index| {
        for (self.entries.items[index + 1 ..]) |other| {
            if (std.mem.eql(u8, entry.name, other.name)) return error.DuplicateAssetName;
            if (entry.uuid.eql(other.uuid)) return error.DuplicateAssetUuid;
        }
    }
}

const test_registry_json =
    \\[
    \\  {
    \\    "name": "test_texture",
    \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
    \\    "source_path": "textures/test_texture.png",
    \\    "metadata": {
    \\      "texture": {
    \\        "color_space": "linear"
    \\      }
    \\    }
    \\  },
    \\  {
    \\    "name": "triangle_vert",
    \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
    \\    "source_path": "shaders/triangle.vert",
    \\    "metadata": {
    \\      "shader": {
    \\        "stage": "vertex",
    \\        "entry_point": "main"
    \\      }
    \\    }
    \\  },
    \\  {
    \\    "name": "triangle_frag",
    \\    "uuid": "5d603c79-2c04-448b-b7c8-bc2d449a6d18",
    \\    "source_path": "shaders/triangle.frag",
    \\    "metadata": {
    \\      "shader": {
    \\        "stage": "fragment",
    \\        "entry_point": "main"
    \\      }
    \\    }
    \\  },
    \\  {
    \\    "name": "demo",
    \\    "uuid": "8a6f2c1e-3b4d-4e5f-9a0b-1c2d3e4f5a6b",
    \\    "source_path": "scenes/demo.json",
    \\    "metadata": {
    \\      "scene": {}
    \\    }
    \\  }
    \\]
;

// The test that proves the Zig declaration and the on-disk shape agree: it fails the moment a
// field is renamed or reordered on one side only.
test "registry round-trips through json byte-for-byte" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(), test_registry_json);
    try std.testing.expectEqual(@as(usize, 4), registry.entries.items.len);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try registry.write(&out.writer);

    try std.testing.expectEqualStrings(test_registry_json, out.written());
}

test "entry kind and handle follow the metadata tag" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(), test_registry_json);

    const texture_entry = registry.find("test_texture") orelse return error.AssetNotFound;
    try std.testing.expectEqual(format.Kind.texture, texture_entry.kind());
    try std.testing.expectEqual(format.Kind.texture, texture_entry.handle().kind());
    try std.testing.expect(texture_entry.handle().uuid().eql(texture_entry.uuid));

    const shader_entry = registry.find("triangle_vert") orelse return error.AssetNotFound;
    try std.testing.expectEqual(format.Kind.shader, shader_entry.kind());
    try std.testing.expectEqual(format.Kind.shader, shader_entry.handle().kind());
    try std.testing.expectEqual(shader.Stage.vertex, shader_entry.metadata.shader.stage);
}

test "metadata defaults fill in for omitted fields" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(),
        \\[
        \\  {"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\   "source_path": "shaders/a.vert", "metadata": {"shader": {"stage": "vertex"}}},
        \\  {"name": "b", "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\   "source_path": "textures/b.png", "metadata": {"texture": {}}}
        \\]
    );

    const shader_entry = registry.find("a") orelse return error.AssetNotFound;
    try std.testing.expectEqualStrings("main", shader_entry.metadata.shader.entry_point);

    const texture_entry = registry.find("b") orelse return error.AssetNotFound;
    try std.testing.expectEqual(texture.ColorSpace.linear, texture_entry.metadata.texture.color_space);
}

test "registry rejects unknown kinds, bad uuids and duplicates" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expectError(error.UnknownField, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "meshes/a.obj", "metadata": {"mesh": {}}}]
    ));

    try std.testing.expectError(error.InvalidCharacter, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "not-a-uuid",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}}]
    ));

    try std.testing.expectError(error.DuplicateAssetName, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}},
        \\ {"name": "a", "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\  "source_path": "textures/b.png", "metadata": {"texture": {}}}]
    ));

    try std.testing.expectError(error.DuplicateAssetUuid, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}},
        \\ {"name": "b", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/b.png", "metadata": {"texture": {}}}]
    ));
}

test "add and remove preserve file order" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(), test_registry_json);

    try std.testing.expect(registry.remove("triangle_vert"));
    try std.testing.expectEqualStrings("test_texture", registry.entries.items[0].name);
    try std.testing.expectEqualStrings("triangle_frag", registry.entries.items[1].name);
    try std.testing.expectEqualStrings("demo", registry.entries.items[2].name);
    try std.testing.expect(!registry.remove("triangle_vert"));

    const added: Entry = .{
        .name = "triangle_vert",
        .uuid = try handles.Uuid.parse("5c2744fa-966e-4b3f-8b59-897b7f30f16c"),
        .source_path = "shaders/triangle.vert",
        .metadata = .{ .shader = .{ .stage = .vertex } },
    };
    try registry.add(arena.allocator(), added);
    try std.testing.expectEqualStrings("triangle_vert", registry.entries.items[3].name);

    try std.testing.expectError(error.DuplicateAssetName, registry.add(arena.allocator(), added));
}
