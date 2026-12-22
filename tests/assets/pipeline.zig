//! The asset pipeline end to end: `tests/assets/registry.json` through the real `createArtifacts` and
//! `createManifest` (`build/internal/modules.zig`), and the result read back the way the runtime reads
//! it.
//!
//! The build cannot check this itself: `createArtifacts` names each artifact by `format.makeArtifactPath`
//! and `asset_registry manifest` writes the same function's answer into the manifest, but nothing in
//! the build compares the two outcomes — a manifest naming a file the artifact directory does not hold
//! fails only when an app asks for that asset. So every entry is opened, and each kind's bytes are
//! checked to be what the pipeline makes of it: SPIR-V for a shader, a texture baked from the image —
//! its source's texels and every mip level; for a font what the baker made of the TrueType file — a
//! layout naming a page beside it, and a distance field in it; for an atlas, its layout and both pages,
//! the color and the normal map, baked beside it; for a mesh, what the baker made of the model — a
//! layout naming a buffer and pages beside it, each triangle facing where its normal does; for a sound,
//! its source's frames at 16 bits, at its own rate.

const std = @import("std");
const asset = @import("asset");
const zigimg = @import("zigimg");
const fixtures = @import("fixtures");

/// SPIR-V's magic number, as the first word of the module, little-endian on disk.
const spirv_magic = [4]u8{ 0x03, 0x02, 0x23, 0x07 };

test "every manifest entry names an artifact the pipeline made, of its kind" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const manifest_bytes = try std.Io.Dir.cwd().readFileAlloc(io, fixtures.manifest, arena, .limited(1 << 20));
    const manifest = try asset.Manifest.parse(arena, manifest_bytes);
    // The fixtures' two textures, two shaders, a font, an atlas, three meshes, a collision mesh, two
    // sounds, three rigs and a clip: an entry dropped on the way is a miss too.
    try std.testing.expectEqual(@as(usize, 16), manifest.entries.count());

    var shaders: usize = 0;
    var textures: usize = 0;
    var fonts: usize = 0;
    var atlases: usize = 0;
    var meshes: usize = 0;
    var collision_meshes: usize = 0;
    var sounds: usize = 0;
    var rigs: usize = 0;
    var rig_clips: usize = 0;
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
                // Its MSL beside it, converted with its entry point renamed for Metal.
                const msl_path = try asset.makeShaderMslPath(arena, entry.artifact_path);
                const msl = try std.Io.Dir.cwd().readFileAlloc(io, msl_path, arena, .limited(16 << 20));
                try std.testing.expect(std.mem.indexOf(u8, msl, "#include <metal_stdlib>") != null);
                try std.testing.expect(std.mem.indexOf(u8, msl, " " ++ asset.shader.msl_entry_point ++ "(") != null);
                shaders += 1;
            },
            .texture => {
                const metadata = entry.metadata.texture;
                // In the format its metadata says, every level deep, and — uncompressed — level 0 the
                // texels of the source of its own name: the fixtures' two textures differ, so one baked
                // in the other's place fails too. A compressed one is its source's size; that its
                // blocks hold the texels is the baker's test.
                const source_name = std.fs.path.stem(entry.artifact_path);
                const source_path = try std.fs.path.join(arena, &.{ fixtures.source_root, "textures", source_name });
                const image = try asset.TextureImage.parse(bytes);
                try std.testing.expectEqual(asset.TextureImage.chooseColorFormat(metadata.color_space, metadata.compression), image.format);
                try std.testing.expectEqual(asset.TextureImage.countLevels(image.size), image.levels);
                switch (metadata.compression) {
                    .none => try expectSourceTexels(arena, source_path, image),
                    .bc7 => try expectSourceSize(arena, source_path, image),
                }
                textures += 1;
            },
            .font => {
                try expectBakedFont(arena, entry.artifact_path, bytes);
                fonts += 1;
            },
            .atlas => {
                try expectAtlasPages(arena, entry.artifact_path, bytes, entry.metadata.atlas);
                atlases += 1;
            },
            .mesh => {
                try expectBakedMesh(arena, entry.artifact_path, bytes);
                meshes += 1;
            },
            .collision_mesh => {
                try expectBakedCollisionMesh(arena, entry.artifact_path, bytes);
                collision_meshes += 1;
            },
            .sound => {
                try expectBakedSound(arena, entry.artifact_path, bytes);
                sounds += 1;
            },
            // Copied as authored: it reads as its format does.
            .rig => {
                const rig = try asset.Rig.parse(arena, bytes);
                try std.testing.expectEqual(@as(usize, 2), rig.bones.len);
                rigs += 1;
            },
            .rig_clip => {
                const clip = try asset.RigClip.parse(arena, bytes);
                try std.testing.expectEqual(@as(f32, 1), clip.duration);
                rig_clips += 1;
            },
            else => return error.UnexpectedFixtureKind,
        }
    }
    try std.testing.expectEqual(@as(usize, 2), shaders);
    try std.testing.expectEqual(@as(usize, 2), textures);
    try std.testing.expectEqual(@as(usize, 1), fonts);
    try std.testing.expectEqual(@as(usize, 1), atlases);
    try std.testing.expectEqual(@as(usize, 3), meshes);
    try std.testing.expectEqual(@as(usize, 1), collision_meshes);
    try std.testing.expectEqual(@as(usize, 2), sounds);
    try std.testing.expectEqual(@as(usize, 3), rigs);
    try std.testing.expectEqual(@as(usize, 1), rig_clips);
}

/// A sound baked from its source, told by the artifact's name: `blip.wav`, 1000 mono frames at
/// 22.05 kHz of 16-bit PCM, baked to exactly its samples; `tone.ogg`, 4410 stereo frames at 44.1 kHz of
/// a 441 Hz sine at 12000, the right channel the left's negative, encoded through libvorbis — lossy, so
/// each sample is held to the sine within 600 of it, which left and right swapped or the frames read at
/// another pace miss by the sine's whole height.
fn expectBakedSound(arena: std.mem.Allocator, artifact_path: []const u8, bytes: []const u8) !void {
    const clip = try asset.SoundClip.parse(bytes);
    const samples = try arena.alloc(i16, @as(usize, clip.frame_count) * clip.channels);
    clip.readSamples(samples);
    const name = std.fs.path.stem(artifact_path);
    if (std.mem.eql(u8, name, "blip")) {
        try std.testing.expectEqual(@as(u8, 1), clip.channels);
        try std.testing.expectEqual(@as(u32, 22_050), clip.rate);
        try std.testing.expectEqual(@as(u32, 1000), clip.frame_count);
        // A canonical WAV: its samples follow a header of 44 bytes, as the artifact's follow its own.
        const source = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, try std.fs.path.join(arena, &.{ fixtures.source_root, "sounds", "blip.wav" }), arena, .limited(1 << 20));
        try std.testing.expectEqualStrings("data", source[36..40]);
        try std.testing.expectEqualSlices(u8, source[44..], clip.samples);
    } else if (std.mem.eql(u8, name, "tone")) {
        try std.testing.expectEqual(@as(u8, 2), clip.channels);
        try std.testing.expectEqual(@as(u32, 44_100), clip.rate);
        try std.testing.expectEqual(@as(u32, 4410), clip.frame_count);
        for (0..clip.frame_count) |frame| {
            const expected = 12000 * @sin(2 * std.math.pi * 441 * @as(f64, @floatFromInt(frame)) / 44_100);
            try std.testing.expect(@abs(@as(f64, @floatFromInt(samples[2 * frame])) - expected) < 600);
            try std.testing.expect(@abs(@as(f64, @floatFromInt(samples[2 * frame + 1])) + expected) < 600);
        }
    } else return error.UnexpectedFixtureSound;
}

/// The cube (`cube.glb`) baked as a collision mesh: its 24 drawn corners welded to the cube's 8, its
/// twelve triangles, each edge of the cube real and no face's diagonal, the buffer what a load accepts,
/// and placed by its two nodes as the drawn mesh is.
fn expectBakedCollisionMesh(arena: std.mem.Allocator, layout_path: []const u8, bytes: []const u8) !void {
    const layout = try asset.CollisionMeshLayout.parse(arena, bytes);
    const read = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, try asset.makePagePath(arena, layout_path, layout.buffer), arena, .limited(1 << 20));
    const buffer = try arena.alignedAlloc(u8, .@"4", read.len);
    @memcpy(buffer, read);
    try layout.validateBuffer(buffer);
    try std.testing.expectEqual(@as(u32, 8), layout.vertex_count);
    try std.testing.expectEqual(@as(u32, 12), layout.triangle_count);
    try std.testing.expectEqual(asset.CollisionMeshLayout.Bounds{ .min = .{ 1.5, 0.5, -0.5 }, .max = .{ 2.5, 1.5, 0.5 } }, layout.bounds);
    const parts = layout.split(buffer);
    var real: u32 = 0;
    for (parts.triangles, parts.edges) |triangle, edges| for (0..3) |slot| {
        const a = parts.positions[triangle[slot]];
        const b = parts.positions[triangle[(slot + 1) % 3]];
        var differ: u32 = 0;
        for (a, b) |p, q| differ += @intFromBool(p != q);
        const is_real = edges & (@as(u8, 1) << @intCast(slot)) != 0;
        try std.testing.expectEqual(differ == 1, is_real);
        real += @intFromBool(is_real);
    };
    try std.testing.expectEqual(@as(u32, 24), real);
}

/// One of the two hand-made models, baked: its layout, the buffer beside it holding what the layout
/// says, every triangle counterclockwise from the side its normal faces — which, written component-wise
/// in egg-9's left-handed space, puts `cross(b - a, c - a)` against the normal. The quad (`quad.gltf`,
/// its buffer and images files beside it, one named with a space its `uri` escapes) has its two images
/// copied as pages, read in their roles' color spaces, and tangents MikkTSpace made, its normal map's
/// green up the image, along +y; the cube (`cube.glb`) is placed by its two nodes; the sphere
/// (`sphere.glb`), of 8192 triangles, is the smallest a submesh is cut into clusters at.
fn expectBakedMesh(arena: std.mem.Allocator, layout_path: []const u8, bytes: []const u8) !void {
    const io = std.testing.io;
    const layout = try asset.MeshLayout.parse(arena, bytes);
    const buffer = try std.Io.Dir.cwd().readFileAlloc(io, try asset.makePagePath(arena, layout_path, layout.buffer), arena, .limited(1 << 20));
    try layout.validateBuffer(buffer);
    const Vertex = asset.MeshLayout.Vertex;
    var reader: std.Io.Reader = .fixed(buffer);
    const vertices = try arena.alloc(Vertex, layout.vertex_count);
    for (vertices) |*vertex| for (@as(*[12]u32, @ptrCast(vertex))) |*bits| {
        bits.* = try reader.takeInt(u32, .little);
    };
    const indices = try arena.alloc(u32, layout.index_count);
    for (indices) |*index| index.* = try reader.takeInt(u32, .little);
    const Math = struct {
        fn sub(a: [3]f32, b: [3]f32) @Vector(3, f32) {
            return @as(@Vector(3, f32), a) - @as(@Vector(3, f32), b);
        }
        fn cross(a: @Vector(3, f32), b: @Vector(3, f32)) @Vector(3, f32) {
            return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
        }
        fn expectFacing(points: []const Vertex, corners: [3]u32) !void {
            const a = points[corners[0]];
            const facing = cross(sub(points[corners[1]].position, a.position), sub(points[corners[2]].position, a.position));
            try std.testing.expect(@reduce(.Add, facing * @as(@Vector(3, f32), a.normal)) < 0);
        }
    };
    // Each level's triangles, and each cluster's through its own vertices.
    for (layout.submeshes) |submesh| for (submesh.levels) |level| {
        var at: usize = level.first_index;
        while (at < level.first_index + level.index_count) : (at += 3) try Math.expectFacing(vertices, indices[at..][0..3].*);
    };
    const clusters = try arena.alloc(asset.MeshLayout.Cluster, layout.cluster_count);
    for (clusters) |*cluster| try reader.readSliceAll(std.mem.asBytes(cluster));
    const triangles = try arena.alloc(asset.MeshLayout.ClusterTriangle, layout.cluster_triangle_count);
    try reader.readSliceAll(std.mem.sliceAsBytes(triangles));
    for (clusters) |cluster| {
        const own = indices[cluster.first_index..][0..cluster.vertex_count];
        for (triangles[cluster.first_triangle..][0..cluster.triangle_count]) |corners| try Math.expectFacing(vertices, .{ own[corners[0]], own[corners[1]], own[corners[2]] });
    }

    if (std.mem.eql(u8, std.fs.path.stem(layout_path), "sphere")) {
        const run = layout.submeshes[0].clusters orelse return error.TestExpectedClusters;
        try std.testing.expectEqual(layout.cluster_count, run.count);
        try std.testing.expectEqual(@as(u32, 8192 * 3), layout.submeshes[0].levels[0].index_count);
        return;
    }
    if (std.mem.eql(u8, std.fs.path.stem(layout_path), "cube")) {
        try std.testing.expectEqual(@as(u32, 24), layout.vertex_count);
        try std.testing.expectEqual(@as(u32, 36), layout.index_count);
        // The unit cube moved up one by its node and two along x by the root; z is symmetric.
        try std.testing.expectEqual(asset.MeshLayout.Bounds{ .min = .{ 1.5, 0.5, -0.5 }, .max = .{ 2.5, 1.5, 0.5 } }, layout.bounds);
        return;
    }
    try std.testing.expectEqual(@as(u32, 4), layout.vertex_count);
    try std.testing.expectEqual(@as(usize, 2), layout.textures.len);
    const sources = [_][]const u8{ "quad_color.png", "quad normal.png" };
    // BC7 always, in the color space of the page's role.
    const formats = [_]asset.TextureImage.Format{ .bc7_srgb, .bc7_unorm };
    for (layout.textures, sources, formats) |texture, source_name, format| {
        const page = try std.Io.Dir.cwd().readFileAlloc(io, try asset.makePagePath(arena, layout_path, texture.page), arena, .limited(1 << 20));
        const image = try asset.TextureImage.parse(page);
        try std.testing.expectEqual(format, image.format);
        try expectSourceSize(arena, try std.fs.path.join(arena, &.{ fixtures.source_root, "meshes", source_name }), image);
    }
    for (vertices) |vertex| {
        const green = Math.cross(vertex.normal, vertex.tangent[0..3].*) * @as(@Vector(3, f32), @splat(vertex.tangent[3]));
        for ([3]f32{ 0, 1, 0 }, @as([3]f32, green)) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-6);
    }
}

/// Level 0 of `image` is the texels of the image at `source_path`, decoded.
fn expectSourceTexels(arena: std.mem.Allocator, source_path: []const u8, image: asset.TextureImage) !void {
    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var source = try zigimg.Image.fromFilePath(arena, std.testing.io, source_path, &read_buffer);
    defer source.deinit(arena);
    try source.convert(arena, .rgba32);
    try std.testing.expectEqual(asset.TextureImage.Size{ .w = @intCast(source.width), .h = @intCast(source.height) }, image.size);
    try std.testing.expectEqualSlices(u8, source.rawBytes(), image.level(0));
}

/// `image` is the size of the image at `source_path`.
fn expectSourceSize(arena: std.mem.Allocator, source_path: []const u8, image: asset.TextureImage) !void {
    var read_buffer: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var source = try zigimg.Image.fromFilePath(arena, std.testing.io, source_path, &read_buffer);
    defer source.deinit(arena);
    try std.testing.expectEqual(asset.TextureImage.Size{ .w = @intCast(source.width), .h = @intCast(source.height) }, image.size);
}

/// The hand-made `bumps` atlas: its layout, and beside it the page and the normal map its registry
/// entry names, each baked at the size the layout says and as many levels deep as its padding allows
/// — the page in the atlas's color space, the normal map linear, its tilted frame's texel the normal
/// it was painted.
fn expectAtlasPages(arena: std.mem.Allocator, layout_path: []const u8, bytes: []const u8, metadata: asset.AtlasLayout.MetaData) !void {
    const layout = try asset.AtlasLayout.parse(arena, bytes);
    try std.testing.expectEqual(@as(usize, 2), layout.frames.len);
    const normal_map = metadata.normal_map orelse return error.TestExpectedNormalMap;
    // Uncompressed, so the normal map's texel can be read back exactly.
    try std.testing.expectEqual(asset.texture.Compression.none, metadata.compression);
    const page_format = asset.TextureImage.chooseColorFormat(metadata.color_space, metadata.compression);
    for ([_][]const u8{ layout.meta.image, normal_map }, [_]asset.TextureImage.Format{ page_format, .rgba8_unorm }) |name, format| {
        const page_path = try asset.makeAtlasPagePath(arena, layout_path, name);
        const page_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, page_path, arena, .limited(1 << 20));
        const page = try asset.TextureImage.parse(page_bytes);
        try std.testing.expectEqual(format, page.format);
        try std.testing.expectEqual(asset.TextureImage.Size{ .w = layout.meta.size.w, .h = layout.meta.size.h }, page.size);
        try std.testing.expectEqual(layout.countMipLevels(asset.TextureImage.countLevels(page.size)), page.levels);
        if (name.ptr != normal_map.ptr) continue;
        const tilted = layout.frames[layout.find("tilted").?].frame;
        const at = ((tilted.y + 1) * page.size.w + tilted.x + 1) * 4;
        try std.testing.expectEqualSlices(u8, &.{ 37, 128, 218, 255 }, page.level(0)[at..][0..4]);
    }
}

/// Inter, baked as the fixture registry says (ASCII at 48 pixels per em, 8 pixels of range): every
/// printable ASCII glyph, a kerning pair the face is known for, a page mipped five levels deep, and
/// whose field reads inside a stroke as inside and around a glyph as outside.
fn expectBakedFont(arena: std.mem.Allocator, layout_path: []const u8, bytes: []const u8) !void {
    const layout = try asset.FontLayout.parse(arena, bytes);
    try std.testing.expectEqual(@as(usize, 95), layout.glyphs.len);
    try std.testing.expectEqual(@as(u32, 48), layout.bake_size);
    try std.testing.expect(layout.find('A').?.advance > 0);
    try std.testing.expectEqual(@as(?asset.FontLayout.Ink, null), layout.find(' ').?.ink);
    try std.testing.expect(layout.findKerning('A', 'V') < 0);
    try std.testing.expect(layout.ascent > 0 and layout.descent < 0 and layout.line_height > layout.ascent - layout.descent - 0.001);
    // Its glyphs far enough apart for five mip levels, so text a sixteenth of its bake size reads a
    // level made for it (the baker's `mip_gap`).
    try std.testing.expectEqual(@as(u32, 5), layout.countMipLevels(10));

    // The page sits beside the layout, baked at the size the layout says, one byte a texel, and
    // those five levels deep.
    const page_path = try asset.makePagePath(arena, layout_path, layout.page);
    const page_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, page_path, arena, .limited(16 << 20));
    const page = try asset.TextureImage.parse(page_bytes);
    try std.testing.expectEqual(asset.TextureImage.Format.r8_unorm, page.format);
    try std.testing.expectEqual(asset.TextureImage.Size{ .w = layout.page_size.w, .h = layout.page_size.h }, page.size);
    try std.testing.expectEqual(@as(u32, 5), page.levels);
    const texels = page.level(0);
    const width = page.size.w;

    // `I` is one upright stroke: its field's center is inside it (above 128, the edge), and the corner
    // of its field — the padding, four pixels past the outline — is outside.
    const stem = layout.find('I').?.ink.?.rect;
    const center = texels[(stem.y + stem.h / 2) * width + stem.x + stem.w / 2];
    const corner = texels[stem.y * width + stem.x];
    try std.testing.expect(center > 128);
    try std.testing.expect(corner < 128);
}
