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

/// One hand-authored source asset: its name, its uuid, its source path relative to the directory
/// `registry.json` is in, and its metadata.
///
/// Field names are the JSON keys verbatim — `std.json` derives both directions from this
/// declaration, so renaming a field renames the key.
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

/// In file order, so rewriting the registry keeps `registry.json`'s order and its diff small.
/// Registries are small; lookups scan.
entries: std.ArrayList(Entry) = .empty,

/// Every string in the returned registry is owned by `allocator` and lives exactly as long as it
/// does — pass an arena. Unknown fields are refused (`error.UnknownField`), as are a name or uuid used
/// twice (`AssetNameTaken`, `AssetUuidTaken`), two sources building to one artifact
/// (`ArtifactPathTaken`, `findSharedArtifact`) and metadata its kind's `validate` refuses.
/// What a registry is refused with, read or written: an entry's metadata, and a name, uuid or artifact
/// two entries share.
pub const ValidateError = format.texture.ValidateError || format.AtlasLayout.MetaData.ValidateError || format.font.MetaData.ValidateError || error{ AssetNameTaken, AssetUuidTaken, ArtifactPathTaken };

/// What `parse` fails with: the JSON, and `ValidateError`.
pub const ParseError = std.json.ParseError(std.json.Scanner) || ValidateError;

/// What `add` refuses: a name or uuid already taken.
pub const AddError = std.mem.Allocator.Error || error{ AssetNameTaken, AssetUuidTaken };

pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) ParseError!Registry {
    const parsed = try std.json.parseFromSliceLeaky([]Entry, allocator, bytes, .{});

    const registry: Registry = .{ .entries = .fromOwnedSlice(parsed) };
    try registry.validate();
    return registry;
}

/// Needs no allocator: `Uuid.jsonStringify` formats into a stack buffer. Refuses a registry `parse`
/// would refuse, so the tool cannot write one the next build cannot read.
pub fn write(self: Registry, writer: *std.Io.Writer) (std.Io.Writer.Error || ValidateError)!void {
    try self.validate();
    // An optional field left unset is left out, as the file had it: the field's default fills it on
    // the next read, and adding one to a kind does not write `null` into every entry of it.
    try std.json.Stringify.value(self.entries.items, .{ .whitespace = .indent_2, .emit_null_optional_fields = false }, writer);
}

/// Frees only the entry list. Entry strings belong to the allocator `parse` was given.
pub fn deinit(self: *Registry, allocator: std.mem.Allocator) void {
    self.entries.deinit(allocator);
    self.* = undefined;
}

/// The entry named `name`, to read or change in place (`asset_registry set` writes through it).
// `*Registry`, not `*const`: a const receiver would still compile, since `ArrayList.items` leaves the
// elements mutable, and would say read-only of the write path.
pub fn find(self: *Registry, name: []const u8) ?*Entry {
    for (self.entries.items) |*entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    return null;
}

fn findByUuid(self: *Registry, uuid: handles.Uuid) ?*Entry {
    for (self.entries.items) |*entry| {
        if (entry.uuid.eql(uuid)) return entry;
    }
    return null;
}

/// `entry`'s strings must outlive the registry; `allocator` only grows the entry list.
pub fn add(self: *Registry, allocator: std.mem.Allocator, entry: Entry) AddError!void {
    if (self.find(entry.name) != null) return error.AssetNameTaken;
    if (self.findByUuid(entry.uuid) != null) return error.AssetUuidTaken;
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

/// Two entries whose sources build to one artifact file (`format.isSameArtifact`): the same kind and
/// the same basename, in two directories.
pub const SharedArtifact = struct {
    first: *const Entry,
    second: *const Entry,
};

/// The first two entries, in file order, that build to one artifact, or `null` when every entry has its
/// own. A registry holding such a pair is refused (`error.ArtifactPathTaken`); this names them.
pub fn findSharedArtifact(self: *const Registry) ?SharedArtifact {
    for (self.entries.items, 0..) |*entry, index| {
        for (self.entries.items[index + 1 ..]) |*other| {
            if (entry.kind() == other.kind() and format.isSameArtifact(entry.kind(), entry.source_path, other.source_path)) {
                return .{ .first = entry, .second = other };
            }
        }
    }
    return null;
}

fn validate(self: *const Registry) !void {
    for (self.entries.items, 0..) |entry, index| {
        switch (entry.metadata) {
            inline else => |metadata| if (comptime std.meta.hasFn(@TypeOf(metadata), "validate")) try metadata.validate(),
        }
        for (self.entries.items[index + 1 ..]) |other| {
            if (std.mem.eql(u8, entry.name, other.name)) return error.AssetNameTaken;
            if (entry.uuid.eql(other.uuid)) return error.AssetUuidTaken;
        }
    }
    if (self.findSharedArtifact() != null) return error.ArtifactPathTaken;
}

const test_registry_json =
    \\[
    \\  {
    \\    "name": "test_texture",
    \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
    \\    "source_path": "textures/test_texture.png",
    \\    "metadata": {
    \\      "texture": {
    \\        "color_space": "linear",
    \\        "pixels_per_unit": 100,
    \\        "filter": "linear",
    \\        "mipmaps": true,
    \\        "compression": "bc7"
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
    \\  },
    \\  {
    \\    "name": "coin",
    \\    "uuid": "3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f",
    \\    "source_path": "prefabs/coin.json",
    \\    "metadata": {
    \\      "prefab": {}
    \\    }
    \\  },
    \\  {
    \\    "name": "jump",
    \\    "uuid": "9e8d7c6b-5a49-4382-a716-f5e4d3c2b1a0",
    \\    "source_path": "sounds/jump.wav",
    \\    "metadata": {
    \\      "sound": {}
    \\    }
    \\  },
    \\  {
    \\    "name": "hero",
    \\    "uuid": "4b1c9e2a-6d3f-4a8b-9c7e-2f1a0b3c4d5e",
    \\    "source_path": "rigs/hero.json",
    \\    "metadata": {
    \\      "rig": {}
    \\    }
    \\  },
    \\  {
    \\    "name": "hero_attack",
    \\    "uuid": "7e6d5c4b-3a29-4180-9f8e-7d6c5b4a3928",
    \\    "source_path": "rigs/hero_attack.json",
    \\    "metadata": {
    \\      "rig_clip": {}
    \\    }
    \\  }
    \\]
;

// Fails when the Zig declaration and the on-disk shape disagree: a field renamed or reordered on one
// side only.
test "registry round-trips through json byte-for-byte" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(), test_registry_json);
    try std.testing.expectEqual(@as(usize, 8), registry.entries.items.len);

    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try registry.write(&out.writer);

    try std.testing.expectEqualStrings(test_registry_json, out.written());
}

test "an atlas's normal map is written when set and left out when not, and reads back either way" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const json =
        \\[
        \\  {
        \\    "name": "plain",
        \\    "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\    "source_path": "atlases/plain.json",
        \\    "metadata": {
        \\      "atlas": {
        \\        "color_space": "srgb",
        \\        "pixels_per_unit": 16,
        \\        "filter": "nearest",
        \\        "mipmaps": true,
        \\        "compression": "bc7"
        \\      }
        \\    }
        \\  },
        \\  {
        \\    "name": "bumpy",
        \\    "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\    "source_path": "atlases/bumpy.json",
        \\    "metadata": {
        \\      "atlas": {
        \\        "color_space": "srgb",
        \\        "pixels_per_unit": 16,
        \\        "filter": "nearest",
        \\        "mipmaps": true,
        \\        "compression": "bc7",
        \\        "normal_map": "bumpy_n.png"
        \\      }
        \\    }
        \\  }
        \\]
    ;
    var registry = try Registry.parse(arena.allocator(), json);
    try std.testing.expectEqual(@as(?[]const u8, null), registry.find("plain").?.metadata.atlas.normal_map);
    try std.testing.expectEqualStrings("bumpy_n.png", registry.find("bumpy").?.metadata.atlas.normal_map.?);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try registry.write(&out.writer);
    try std.testing.expectEqualStrings(json, out.written());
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

    const sound_entry = registry.find("jump") orelse return error.AssetNotFound;
    try std.testing.expectEqual(format.Kind.sound, sound_entry.kind());
    try std.testing.expectEqual(format.Kind.sound, sound_entry.handle().kind());
    try std.testing.expect(sound_entry.handle().sound.eql(sound_entry.uuid.as(handles.SoundHandle)));

    const rig_entry = registry.find("hero") orelse return error.AssetNotFound;
    try std.testing.expectEqual(format.Kind.rig, rig_entry.handle().kind());
    try std.testing.expect(rig_entry.handle().rig.eql(rig_entry.uuid.as(handles.RigHandle)));

    const clip_entry = registry.find("hero_attack") orelse return error.AssetNotFound;
    try std.testing.expectEqual(format.Kind.rig_clip, clip_entry.handle().kind());
    try std.testing.expect(clip_entry.handle().rig_clip.eql(clip_entry.uuid.as(handles.RigClipHandle)));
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
        \\  "source_path": "videos/a.webm", "metadata": {"video": {}}}]
    ));

    try std.testing.expectError(error.InvalidCharacter, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "not-a-uuid",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}}]
    ));

    try std.testing.expectError(error.AssetNameTaken, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}},
        \\ {"name": "a", "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\  "source_path": "textures/b.png", "metadata": {"texture": {}}}]
    ));

    try std.testing.expectError(error.AssetUuidTaken, Registry.parse(arena.allocator(),
        \\[{"name": "a", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/a.png", "metadata": {"texture": {}}},
        \\ {"name": "b", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/b.png", "metadata": {"texture": {}}}]
    ));
}

test "two sources building to one artifact are refused on read and on write, and named" {
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const shared =
        \\[{"name": "hero", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "textures/hero.png", "metadata": {"texture": {}}},
        \\ {"name": "old_hero", "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\  "source_path": "textures/old/hero.png", "metadata": {"texture": {}}}]
    ;
    try std.testing.expectError(error.ArtifactPathTaken, Registry.parse(arena.allocator(), shared));

    // One basename of two kinds is two artifacts, in two directories.
    const apart =
        \\[{"name": "hero", "uuid": "59872d1c-8aad-4abd-8757-748038857e51",
        \\  "source_path": "art/hero.json", "metadata": {"atlas": {}}},
        \\ {"name": "hero_level", "uuid": "5c2744fa-966e-4b3f-8b59-897b7f30f16c",
        \\  "source_path": "scenes/hero.json", "metadata": {"scene": {}}}]
    ;
    var registry = try Registry.parse(arena.allocator(), apart);
    try std.testing.expectEqual(null, registry.findSharedArtifact());

    // Moved onto the other's artifact, it is named with the entry it collides with, and not written.
    registry.find("hero_level").?.metadata = .{ .atlas = .{} };
    const found = registry.findSharedArtifact().?;
    try std.testing.expectEqualStrings("hero", found.first.name);
    try std.testing.expectEqualStrings("hero_level", found.second.name);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try std.testing.expectError(error.ArtifactPathTaken, registry.write(&out.writer));
}

test "add and remove preserve file order" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    var registry = try Registry.parse(arena.allocator(), test_registry_json);

    try std.testing.expect(registry.remove("triangle_vert"));
    try std.testing.expectEqualStrings("test_texture", registry.entries.items[0].name);
    try std.testing.expectEqualStrings("triangle_frag", registry.entries.items[1].name);
    try std.testing.expectEqualStrings("demo", registry.entries.items[2].name);
    try std.testing.expectEqualStrings("coin", registry.entries.items[3].name);
    try std.testing.expect(!registry.remove("triangle_vert"));

    const added: Entry = .{
        .name = "triangle_vert",
        .uuid = try handles.Uuid.parse("5c2744fa-966e-4b3f-8b59-897b7f30f16c"),
        .source_path = "shaders/triangle.vert",
        .metadata = .{ .shader = .{ .stage = .vertex } },
    };
    try registry.add(arena.allocator(), added);
    try std.testing.expectEqualStrings("jump", registry.entries.items[4].name);
    try std.testing.expectEqualStrings("hero_attack", registry.entries.items[6].name);
    try std.testing.expectEqualStrings("triangle_vert", registry.entries.items[7].name);

    try std.testing.expectError(error.AssetNameTaken, registry.add(arena.allocator(), added));
}

test "a scale that is not positive is refused, on read and on write" {
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const zero =
        \\[{"name": "page", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/page.json",
        \\  "metadata": {"atlas": {"color_space": "srgb", "pixels_per_unit": 0}}}]
    ;
    try std.testing.expectError(error.PixelsPerUnitInvalid, Registry.parse(arena.allocator(), zero));

    const fine =
        \\[{"name": "page", "uuid": "00000000-0000-4000-8000-0000000000a1", "source_path": "atlases/page.json",
        \\  "metadata": {"atlas": {"color_space": "srgb"}}}]
    ;
    var registry = try Registry.parse(arena.allocator(), fine);
    // Left out, the scale defaults; set to a negative, the registry is not written.
    try std.testing.expectEqual(@as(f32, 100), registry.entries.items[0].metadata.atlas.pixels_per_unit);
    registry.entries.items[0].metadata.atlas.pixels_per_unit = -16;
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try std.testing.expectError(error.PixelsPerUnitInvalid, registry.write(&out.writer));
}
