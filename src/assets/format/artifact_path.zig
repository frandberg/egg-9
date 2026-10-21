//! Where a source asset's built artifact lives, relative to the artifact root.
//!
//! The single definition of the artifact layout. The build graph calls this too (it can, because
//! this directory is pure `std`), so the paths written into `manifest.json` and the paths the build
//! actually writes files to cannot drift apart.

const std = @import("std");

const kind = @import("kind.zig");

/// The generated manifest's filename, at the artifact root beside what it names. A single definition
/// because three places must agree: the build names the `Run` output, the installer names the
/// installed file, and the runtime joins it onto the asset root.
pub const manifest_file_name = "manifest.json";

/// `source_path`'s artifact, relative to the artifact root: `<kind's directory>/<basename>`, a shader
/// gaining `.spv` unless it has it and a font named for its stem, `.json`. Only the basename counts, so two sources of
/// one kind with one basename collide. The caller owns the result.
pub fn artifactPath(allocator: std.mem.Allocator, asset_kind: kind.Kind, source_path: []const u8) ![]u8 {
    const basename = std.fs.path.basename(source_path);
    return switch (asset_kind) {
        .shader => shaderArtifactPath(allocator, basename),
        .texture => textureArtifactPath(allocator, basename),
        .atlas => atlasArtifactPath(allocator, basename),
        .scene => sceneArtifactPath(allocator, basename),
        .tilemap => tilemapArtifactPath(allocator, basename),
        .prefab => prefabArtifactPath(allocator, basename),
        .font => fontArtifactPath(allocator, basename),
    };
}

fn shaderArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    if (std.mem.endsWith(u8, basename, ".spv")) {
        return std.fs.path.join(allocator, &.{ "shaders", basename });
    }

    const artifact_name = try std.fmt.allocPrint(allocator, "{s}.spv", .{basename});
    defer allocator.free(artifact_name);
    return std.fs.path.join(allocator, &.{ "shaders", artifact_name });
}

fn textureArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "textures", basename });
}

/// The *layout* file. An atlas installs a second artifact — its page image — but that one is named
/// by `meta.image` inside the layout rather than derived here, so there is no second path scheme to
/// keep in step. The page sits beside the layout, which is where the loader looks for it.
fn atlasArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "atlases", basename });
}

/// Copied verbatim, like a texture: a scene is read by the app as it was authored.
fn sceneArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "scenes", basename });
}

/// Copied verbatim, as a scene is.
fn prefabArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "prefabs", basename });
}

/// Copied as authored, after the build has parsed and validated it.
fn tilemapArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ "tilemaps", basename });
}

/// The *layout* the baker writes, named for the source's stem — the artifact is not the TrueType file
/// but what was baked from it. The page sits beside it, named by `fontPageName`.
fn fontArtifactPath(allocator: std.mem.Allocator, basename: []const u8) ![]u8 {
    const name = try std.fmt.allocPrint(allocator, "{s}.json", .{stem(basename)});
    defer allocator.free(name);
    return std.fs.path.join(allocator, &.{ "fonts", name });
}

/// The page image a font's source bakes to, as its layout names it: the source's stem, as a PNG. The
/// build passes it to the baker, which writes it into the layout, so the layout and the file beside it
/// agree by construction.
pub fn fontPageName(allocator: std.mem.Allocator, source_path: []const u8) ![]u8 {
    return std.fmt.allocPrint(allocator, "{s}.png", .{stem(std.fs.path.basename(source_path))});
}

fn stem(basename: []const u8) []const u8 {
    const dot = std.mem.lastIndexOfScalar(u8, basename, '.') orelse basename.len;
    return basename[0..dot];
}

/// Where a page image sits — an atlas's or a font's — given the path of the layout that names it.
///
/// A page is relative to the directory holding its layout — the rule Spine documents and this family
/// of formats follows — so the page keeps that relationship wherever the layout is. One definition
/// because the rule has several callers that must agree: the build, which copies an atlas's page
/// beside its layout artifact and resolves the page's *source*, and puts a baked font's page beside
/// its layout; and the runtime loader, which derives either page from `Manifest.Entry.artifact_path`.
pub fn pagePath(allocator: std.mem.Allocator, layout_path: []const u8, image: []const u8) ![]u8 {
    const dir = std.fs.path.dirname(layout_path) orelse "";
    return std.fs.path.join(allocator, &.{ dir, image });
}

test "artifact paths follow the per-kind scheme" {
    const allocator = std.testing.allocator;

    const shader = try artifactPath(allocator, .shader, "shaders/triangle.vert");
    defer allocator.free(shader);
    try std.testing.expectEqualStrings("shaders/triangle.vert.spv", shader);

    const texture = try artifactPath(allocator, .texture, "textures/test.png");
    defer allocator.free(texture);
    try std.testing.expectEqualStrings("textures/test.png", texture);

    const atlas = try artifactPath(allocator, .atlas, "atlases/test_atlas.json");
    defer allocator.free(atlas);
    try std.testing.expectEqualStrings("atlases/test_atlas.json", atlas);

    const scene = try artifactPath(allocator, .scene, "scenes/demo.json");
    defer allocator.free(scene);
    try std.testing.expectEqualStrings("scenes/demo.json", scene);

    const tilemap = try artifactPath(allocator, .tilemap, "tilemaps/ground.json");
    defer allocator.free(tilemap);
    try std.testing.expectEqualStrings("tilemaps/ground.json", tilemap);

    const prefab = try artifactPath(allocator, .prefab, "prefabs/coin.json");
    defer allocator.free(prefab);
    try std.testing.expectEqualStrings("prefabs/coin.json", prefab);

    // A font's artifact is what was baked from it, named for the source's stem.
    const font = try artifactPath(allocator, .font, "fonts/Inter-Regular.ttf");
    defer allocator.free(font);
    try std.testing.expectEqualStrings("fonts/Inter-Regular.json", font);
    const font_page = try fontPageName(allocator, "fonts/Inter-Regular.ttf");
    defer allocator.free(font_page);
    try std.testing.expectEqualStrings("Inter-Regular.png", font_page);

    // Only the basename matters — nested source dirs collapse.
    const nested = try artifactPath(allocator, .texture, "a/b/c/deep.png");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("textures/deep.png", nested);
}

test "an already-compiled shader keeps its .spv name rather than gaining a second one" {
    const allocator = std.testing.allocator;

    const path = try artifactPath(allocator, .shader, "shaders/prebuilt.spv");
    defer allocator.free(path);
    try std.testing.expectEqualStrings("shaders/prebuilt.spv", path);
}

test "a page resolves beside its layout" {
    const allocator = std.testing.allocator;

    const nested = try pagePath(allocator, "atlases/test_atlas.json", "test_atlas.png");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("atlases/test_atlas.png", nested);

    // A layout with no directory component must not produce a leading separator.
    const flat = try pagePath(allocator, "test_atlas.json", "test_atlas.png");
    defer allocator.free(flat);
    try std.testing.expectEqualStrings("test_atlas.png", flat);
}
