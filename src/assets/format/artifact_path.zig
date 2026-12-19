//! Where a source asset's built artifact lives, relative to the artifact root.
//!
//! The single definition of the artifact layout. The build graph calls this too (it can, because
//! this directory is pure `std`), so the paths written into `manifest.json` and the paths the build
//! actually writes files to cannot drift apart.

const std = @import("std");

const kind = @import("kind.zig");
const TextureImage = @import("TextureImage.zig");
const SoundClip = @import("SoundClip.zig");

/// The generated manifest's filename, at the artifact root beside what it names. A single definition
/// because three places must agree: the build names the `Run` output, the installer names the
/// installed file, and the runtime joins it onto the asset root.
pub const manifest_file_name = "manifest.json";

/// `source_path`'s artifact, relative to the artifact root: `<kind's directory>/<basename>`, a shader
/// gaining `.spv` unless it has it, a texture `.texture` (`TextureImage.file_extension`), a font, a
/// mesh and a collision mesh named for their stem, `.json`, and a sound for its stem, `.sound`
/// (`SoundClip.file_extension`). Only the basename counts, so
/// two sources of one kind with one basename build to one file — which `Registry` refuses
/// (`isSameArtifact`). The caller owns the result.
pub fn makeArtifactPath(allocator: std.mem.Allocator, asset_kind: kind.Kind, source_path: []const u8) std.mem.Allocator.Error![]u8 {
    const name = artifactName(asset_kind, source_path);
    const file_name = try std.mem.concat(allocator, u8, &.{ name.base, name.suffix });
    defer allocator.free(file_name);
    return std.fs.path.join(allocator, &.{ kindDirectory(asset_kind), file_name });
}

/// Whether `a` and `b`, two sources of `asset_kind`, build to the same artifact (`makeArtifactPath`).
/// Sources of two kinds never do: each kind has a directory of its own.
pub fn isSameArtifact(asset_kind: kind.Kind, a: []const u8, b: []const u8) bool {
    return artifactName(asset_kind, a).eql(artifactName(asset_kind, b));
}

/// An artifact's file name in two parts: what it keeps of the source's basename, and what its kind
/// appends.
const ArtifactName = struct {
    base: []const u8,
    suffix: []const u8,

    /// Whether the two spell one file name once joined: `a.vert.spv` kept as it is and `a.vert` given
    /// `.spv` are one.
    fn eql(a: ArtifactName, b: ArtifactName) bool {
        const len = a.base.len + a.suffix.len;
        if (len != b.base.len + b.suffix.len) return false;
        for (0..len) |index| {
            if (a.byteAt(index) != b.byteAt(index)) return false;
        }
        return true;
    }

    fn byteAt(self: ArtifactName, index: usize) u8 {
        return if (index < self.base.len) self.base[index] else self.suffix[index - self.base.len];
    }
};

fn artifactName(asset_kind: kind.Kind, source_path: []const u8) ArtifactName {
    const basename = std.fs.path.basename(source_path);
    return switch (asset_kind) {
        // An already-compiled shader keeps its name rather than gaining a second `.spv`.
        .shader => .{ .base = basename, .suffix = if (std.mem.endsWith(u8, basename, ".spv")) "" else ".spv" },
        // The *layout* the baker writes: the artifact is not the TrueType file but what was baked from
        // it. The page sits beside it, named by `makeFontPageName`.
        .font => .{ .base = std.fs.path.stem(basename), .suffix = ".json" },
        // The layout the baker writes, under the name its buffer and pages are named after too.
        .mesh => .{ .base = meshName(source_path), .suffix = ".json" },
        // A collision mesh's the same way, its buffer beside it, in a directory of its own: one model
        // may be a mesh and a collision mesh both.
        .collision_mesh => .{ .base = meshName(source_path), .suffix = ".json" },
        // Baked: what the WAV or Ogg Vorbis file became, named for its stem — so `hit.wav` and `hit.ogg`
        // are one artifact, which `Registry` refuses, as two faces of one name are.
        .sound => .{ .base = std.fs.path.stem(basename), .suffix = SoundClip.file_extension },
        // Baked: the image's name, then what it became — so `hero.png` and `hero.jpg` stay two files.
        .texture => .{ .base = basename, .suffix = TextureImage.file_extension },
        // A scene, a prefab, a tilemap, a rig and a rig clip are copied as authored (a tilemap, a rig
        // and a clip once the build has parsed them). An atlas's is its *layout*: its page is named by `meta.image` inside the layout rather
        // than derived here, and baked beside it (`makeAtlasPagePath`), where the loader looks for it.
        .atlas, .scene, .tilemap, .prefab, .animator, .rig, .rig_clip => .{ .base = basename, .suffix = "" },
    };
}

fn kindDirectory(asset_kind: kind.Kind) []const u8 {
    return switch (asset_kind) {
        .shader => "shaders",
        .texture => "textures",
        .atlas => "atlases",
        .scene => "scenes",
        .tilemap => "tilemaps",
        .prefab => "prefabs",
        .font => "fonts",
        .animator => "animators",
        .mesh => "meshes",
        .collision_mesh => "collision_meshes",
        .sound => "sounds",
        .rig => "rigs",
        .rig_clip => "rig_clips",
    };
}

/// The name a mesh's or a collision mesh's source bakes under — its stem — which its layout,
/// `<name>.json`, its buffer, `<name>.bin`, and a mesh's pages, `<name>_<image>.png` or `.jpg`, are
/// named after (`asset_baker mesh --name`, `collision-mesh --name`). Two sources of one kind and one
/// stem would share a buffer, which `isSameArtifact` refuses.
pub fn meshName(source_path: []const u8) []const u8 {
    return std.fs.path.stem(std.fs.path.basename(source_path));
}

/// The page a font's source bakes to, as its layout names it: the source's stem, as a baked texture.
/// The build passes it to the baker, which writes it into the layout, so the layout and the file beside
/// it agree by construction.
pub fn makeFontPageName(allocator: std.mem.Allocator, source_path: []const u8) std.mem.Allocator.Error![]u8 {
    return std.mem.concat(allocator, u8, &.{ std.fs.path.stem(source_path), TextureImage.file_extension });
}

/// Where a shader's Metal Shading Language sits, given its SPIR-V artifact's path: beside it, `.spv`
/// replaced by `.metal`. One definition because the build writes it there and the runtime loader reads
/// it from `Manifest.Entry.artifact_path`. The caller owns the result.
pub fn makeShaderMslPath(allocator: std.mem.Allocator, spirv_path: []const u8) std.mem.Allocator.Error![]u8 {
    std.debug.assert(std.mem.endsWith(u8, spirv_path, ".spv"));
    return std.mem.concat(allocator, u8, &.{ spirv_path[0 .. spirv_path.len - ".spv".len], ".metal" });
}

/// Where a page image sits — an atlas's or a font's — given the path of the layout that names it.
///
/// A page is relative to the directory holding its layout — the rule Spine documents and this family
/// of formats follows — so the page keeps that relationship wherever the layout is. One definition
/// because the rule has several callers that must agree: the build, which copies an atlas's page
/// beside its layout artifact and resolves the page's *source*, and puts a baked font's page beside
/// its layout; and the runtime loader, which derives either page from `Manifest.Entry.artifact_path`.
pub fn makePagePath(allocator: std.mem.Allocator, layout_path: []const u8, image: []const u8) std.mem.Allocator.Error![]u8 {
    const dir = std.fs.path.dirname(layout_path) orelse "";
    return std.fs.path.join(allocator, &.{ dir, image });
}

/// Where an atlas's page is baked — its `meta.image`, or its normal map — given the layout's path: beside
/// the layout, the image's name with `TextureImage.file_extension` after it. One definition because the
/// build bakes it there and the runtime loader reads it from there, and the page's own name stays the
/// one an exporter wrote into the layout. The caller owns the result.
pub fn makeAtlasPagePath(allocator: std.mem.Allocator, layout_path: []const u8, image: []const u8) std.mem.Allocator.Error![]u8 {
    const page = try makePagePath(allocator, layout_path, image);
    defer allocator.free(page);
    return std.mem.concat(allocator, u8, &.{ page, TextureImage.file_extension });
}

test "artifact paths follow the per-kind scheme" {
    const allocator = std.testing.allocator;

    const shader = try makeArtifactPath(allocator, .shader, "shaders/triangle.vert");
    defer allocator.free(shader);
    try std.testing.expectEqualStrings("shaders/triangle.vert.spv", shader);

    const texture = try makeArtifactPath(allocator, .texture, "textures/test.png");
    defer allocator.free(texture);
    try std.testing.expectEqualStrings("textures/test.png.texture", texture);

    const atlas = try makeArtifactPath(allocator, .atlas, "atlases/test_atlas.json");
    defer allocator.free(atlas);
    try std.testing.expectEqualStrings("atlases/test_atlas.json", atlas);

    const scene = try makeArtifactPath(allocator, .scene, "scenes/demo.json");
    defer allocator.free(scene);
    try std.testing.expectEqualStrings("scenes/demo.json", scene);

    const tilemap = try makeArtifactPath(allocator, .tilemap, "tilemaps/ground.json");
    defer allocator.free(tilemap);
    try std.testing.expectEqualStrings("tilemaps/ground.json", tilemap);

    const prefab = try makeArtifactPath(allocator, .prefab, "prefabs/coin.json");
    defer allocator.free(prefab);
    try std.testing.expectEqualStrings("prefabs/coin.json", prefab);

    const rig = try makeArtifactPath(allocator, .rig, "rigs/hero.json");
    defer allocator.free(rig);
    try std.testing.expectEqualStrings("rigs/hero.json", rig);

    const rig_clip = try makeArtifactPath(allocator, .rig_clip, "rigs/hero_attack.json");
    defer allocator.free(rig_clip);
    try std.testing.expectEqualStrings("rig_clips/hero_attack.json", rig_clip);

    // A font's artifact is what was baked from it, named for the source's stem.
    const font = try makeArtifactPath(allocator, .font, "fonts/Inter-Regular.ttf");
    defer allocator.free(font);
    try std.testing.expectEqualStrings("fonts/Inter-Regular.json", font);
    // A mesh's is its layout, named for the source's stem, as its buffer and pages are.
    const mesh = try makeArtifactPath(allocator, .mesh, "models/crate.glb");
    defer allocator.free(mesh);
    try std.testing.expectEqualStrings("meshes/crate.json", mesh);
    try std.testing.expectEqualStrings("crate", meshName("models/crate.glb"));
    // A collision mesh's too, apart from the mesh of the same model.
    const collision = try makeArtifactPath(allocator, .collision_mesh, "models/crate.glb");
    defer allocator.free(collision);
    try std.testing.expectEqualStrings("collision_meshes/crate.json", collision);

    // A sound's is what was baked from it, named for the source's stem.
    const sound = try makeArtifactPath(allocator, .sound, "sounds/jump.wav");
    defer allocator.free(sound);
    try std.testing.expectEqualStrings("sounds/jump.sound", sound);

    const font_page = try makeFontPageName(allocator, "fonts/Inter-Regular.ttf");
    defer allocator.free(font_page);
    try std.testing.expectEqualStrings("Inter-Regular.texture", font_page);

    // Only the basename matters — nested source dirs collapse.
    const nested = try makeArtifactPath(allocator, .texture, "a/b/c/deep.png");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("textures/deep.png.texture", nested);
}

test "two sources build to one artifact exactly when their artifact paths are equal" {
    const allocator = std.testing.allocator;
    const cases = [_]struct { kind.Kind, []const u8, []const u8, bool }{
        // One basename in two directories, of one kind.
        .{ .texture, "textures/hero.png", "art/hero.png", true },
        .{ .texture, "textures/hero.png", "textures/hero2.png", false },
        // A source named as its artifact, and one the kind's suffix makes so.
        .{ .shader, "shaders/post.frag", "prebuilt/post.frag.spv", true },
        .{ .shader, "shaders/post.frag", "shaders/post.vert", false },
        // A font is its stem: two faces of one name in two formats.
        .{ .font, "fonts/Inter.ttf", "fonts/Inter.otf", true },
        .{ .font, "fonts/Inter.ttf", "fonts/Inter-Bold.ttf", false },
        // A mesh is its stem: a .gltf and a .glb of one name would share a buffer and pages.
        .{ .mesh, "models/crate.gltf", "props/crate.glb", true },
        .{ .mesh, "models/crate.gltf", "models/barrel.gltf", false },
        .{ .collision_mesh, "models/crate.gltf", "props/crate.glb", true },
        // A sound is its stem: a WAV and an Ogg of one name.
        .{ .sound, "sounds/hit.wav", "music/hit.ogg", true },
        .{ .sound, "sounds/hit.wav", "sounds/hit2.wav", false },
    };
    for (cases) |case| {
        const a = try makeArtifactPath(allocator, case[0], case[1]);
        defer allocator.free(a);
        const b = try makeArtifactPath(allocator, case[0], case[2]);
        defer allocator.free(b);
        try std.testing.expectEqual(std.mem.eql(u8, a, b), case[3]);
        try std.testing.expectEqual(case[3], isSameArtifact(case[0], case[1], case[2]));
    }
}

test "a shader's MSL sits beside its SPIR-V, named for it" {
    const allocator = std.testing.allocator;
    const spirv = try makeArtifactPath(allocator, .shader, "shaders/triangle.vert");
    defer allocator.free(spirv);
    const msl = try makeShaderMslPath(allocator, spirv);
    defer allocator.free(msl);
    try std.testing.expectEqualStrings("shaders/triangle.vert.metal", msl);
}

test "an already-compiled shader keeps its .spv name rather than gaining a second one" {
    const allocator = std.testing.allocator;

    const path = try makeArtifactPath(allocator, .shader, "shaders/prebuilt.spv");
    defer allocator.free(path);
    try std.testing.expectEqualStrings("shaders/prebuilt.spv", path);
}

test "a page resolves beside its layout" {
    const allocator = std.testing.allocator;

    const nested = try makePagePath(allocator, "atlases/test_atlas.json", "test_atlas.png");
    defer allocator.free(nested);
    try std.testing.expectEqualStrings("atlases/test_atlas.png", nested);

    // A layout with no directory component must not produce a leading separator.
    const flat = try makePagePath(allocator, "test_atlas.json", "test_atlas.png");
    defer allocator.free(flat);
    try std.testing.expectEqualStrings("test_atlas.png", flat);

    // Baked, an atlas's page keeps the name its layout gives it, the baked texture's after it.
    const baked = try makeAtlasPagePath(allocator, "atlases/test_atlas.json", "pages/test_atlas.png");
    defer allocator.free(baked);
    try std.testing.expectEqualStrings("atlases/pages/test_atlas.png.texture", baked);
}
