const std = @import("std");

const kind = @import("kind.zig");

/// A sanity bound on reading a registry or an atlas layout — small, hand-authored or
/// exporter-written files. One constant because the build reads `registry.json` at configure time
/// and `asset_registry` reads the same file at make time; `format/` is the only place both can see.
pub const max_source_bytes = 16 * 1024 * 1024;

/// A registry entry as the build graph sees it: everything but the identity.
///
/// `build/assets/assets.zig` reads `registry.json` as a `[]AssetSpec` with `ignore_unknown_fields`,
/// which drops the `uuid` key it has no type for. One shape, two readers — there is deliberately no
/// build-local copy of the entry struct, and the build never handles a uuid.
pub const AssetSpec = struct {
    name: []const u8,
    source_path: []const u8,
    metadata: kind.MetaData,
};

/// The default asset name for a source path, as `asset_registry add` assigns it when no `--name` is
/// given. Free-form names are still legal — this is only the default.
///
/// The rule is per-kind because the extension means different things. For a shader it is part of
/// the identity, since `triangle.vert` and `triangle.frag` differ only by it, so the dots become
/// underscores. For anything else the extension is incidental and is dropped.
///
/// Nothing is sanitised beyond that: `Registry.Entry.name` is free-form, and the generated
/// `asset_names.zig` quotes whatever is not already a bare identifier.
pub fn nameFromSourcePath(
    allocator: std.mem.Allocator,
    asset_kind: kind.Kind,
    source_path: []const u8,
) ![]u8 {
    const basename = std.fs.path.basename(source_path);

    switch (asset_kind) {
        .shader => {
            const name = try allocator.dupe(u8, basename);
            for (name) |*char| {
                if (char.* == '.') char.* = '_';
            }
            return name;
        },
        .texture, .atlas, .scene, .tilemap, .prefab, .font => {
            const dot = std.mem.lastIndexOfScalar(u8, basename, '.') orelse basename.len;
            return allocator.dupe(u8, basename[0..dot]);
        },
    }
}

test "the default name reproduces the registry's own naming" {
    const allocator = std.testing.allocator;

    // A shader keeps its extension, because it is what distinguishes the stages.
    const vert = try nameFromSourcePath(allocator, .shader, "shaders/triangle.vert");
    defer allocator.free(vert);
    try std.testing.expectEqualStrings("triangle_vert", vert);

    const frag = try nameFromSourcePath(allocator, .shader, "shaders/triangle.frag");
    defer allocator.free(frag);
    try std.testing.expectEqualStrings("triangle_frag", frag);

    // A texture, an atlas and a scene drop theirs.
    const texture = try nameFromSourcePath(allocator, .texture, "textures/test_texture.png");
    defer allocator.free(texture);
    try std.testing.expectEqualStrings("test_texture", texture);

    const atlas = try nameFromSourcePath(allocator, .atlas, "atlases/test_atlas.json");
    defer allocator.free(atlas);
    try std.testing.expectEqualStrings("test_atlas", atlas);

    const scene = try nameFromSourcePath(allocator, .scene, "scenes/demo.json");
    defer allocator.free(scene);
    try std.testing.expectEqualStrings("demo", scene);
}

test "a name with no extension or no directory still works" {
    const allocator = std.testing.allocator;

    const bare = try nameFromSourcePath(allocator, .texture, "hero");
    defer allocator.free(bare);
    try std.testing.expectEqualStrings("hero", bare);

    const flat = try nameFromSourcePath(allocator, .shader, "post.vert");
    defer allocator.free(flat);
    try std.testing.expectEqualStrings("post_vert", flat);
}
