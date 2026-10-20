//! The asset pipeline end to end: `tests/assets/registry.json` through the real `createArtifacts` and
//! `createManifest` (`build.zig`'s `addTests`), and the result read back the way the runtime reads it.
//!
//! The build cannot check this itself: `createArtifacts` names each artifact by `format.artifactPath`
//! and `asset_registry manifest` writes the same function's answer into the manifest, but nothing compared
//! the two outcomes — a manifest naming a file the artifact directory does not hold fails only when an
//! app asks for that asset. So every entry is opened, and each kind's bytes are checked to be what
//! the pipeline makes of it: SPIR-V for a shader, the PNG it copied for a texture.

const std = @import("std");
const asset = @import("asset");
const fixtures = @import("fixtures");

/// SPIR-V's magic number, as the first word of the module, little-endian on disk.
const spirv_magic = [4]u8{ 0x03, 0x02, 0x23, 0x07 };
const png_signature = [8]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };

test "every manifest entry names an artifact the pipeline made, of its kind" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const manifest_bytes = try std.Io.Dir.cwd().readFileAlloc(io, fixtures.manifest, arena, .limited(1 << 20));
    const manifest = try asset.Manifest.parse(arena, manifest_bytes);
    // The fixtures' two textures and two shaders: an entry dropped on the way is a miss too.
    try std.testing.expectEqual(@as(usize, 4), manifest.entries.count());

    var shaders: usize = 0;
    var textures: usize = 0;
    for (manifest.entries.values()) |entry| {
        // A default build's manifest names artifacts absolutely, inside the artifact directory — which
        // the build hands this test relative to the build root, where the test runs.
        const inside = try std.mem.concat(arena, u8, &.{ fixtures.artifact_root, "/" });
        try std.testing.expect(std.fs.path.isAbsolute(entry.artifact_path));
        try std.testing.expect(std.mem.indexOf(u8, entry.artifact_path, inside) != null);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, entry.artifact_path, arena, .limited(16 << 20)) catch |err| {
            std.debug.print("manifest names '{s}', which the artifacts do not hold: {t}\n", .{ entry.artifact_path, err });
            return err;
        };
        switch (entry.kind()) {
            .shader => {
                try std.testing.expect(std.mem.startsWith(u8, bytes, &spirv_magic));
                shaders += 1;
            },
            .texture => {
                try std.testing.expect(std.mem.startsWith(u8, bytes, &png_signature));
                textures += 1;
            },
            else => return error.UnexpectedFixtureKind,
        }
    }
    try std.testing.expectEqual(@as(usize, 2), shaders);
    try std.testing.expectEqual(@as(usize, 2), textures);
}
