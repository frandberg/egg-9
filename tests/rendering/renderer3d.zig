//! Golden-image tests of the 3D renderer: `zig build test-golden`.
//!
//! Meshes made in code — a layout, a buffer and pages written into an artifact root of the test's own,
//! loaded by the real asset manager on a headless device — drawn through `Renderer3D` onto a readable
//! output and read back. As the 2D golden test does, each scene is checked by probes whose values are
//! derived by hand beside them, and the first by a reference image too (`references/scene3d.png`;
//! `EGG9_UPDATE_GOLDEN=1` rewrites it).
//!
//! The quad every scene draws is a unit square facing -z, toward a camera behind it looking along +z,
//! its texture upright: u along +x, v down the image. Its texture is 2x2, sampled nearest — red, green
//! over blue, white — so each quadrant of the quad is one color, and which lands where says the
//! orientation.

const std = @import("std");
const engine = @import("egg-9");
const gpu_backend = @import("gpu_backend");
const asset = @import("asset");
const asset_manager = @import("asset_manager");
const reference = @import("reference.zig");
const pipeline_fixtures = @import("fixtures");

const math = engine.math;
const Gpu = engine.Gpu;
const Renderer3D = engine.renderer3d.Renderer3D;
const MeshLayout = asset.MeshLayout;
const GpuManager = asset_manager.Manager(.{ .gpu = .{} });
const gpu_config = gpu_backend.testing.headless(1);
const Backend = gpu_backend.Backend(gpu_config);

const size = math.Size2Du{ .width = 64, .height = 64 };
const reference_path = "tests/rendering/references/scene3d.png";

/// The clear every scene shows around what it draws: 0.1 linear, sRGB 0.349, 89.
const clear: [4]u8 = .{ 89, 89, 89, 255 };
/// Each color at half its light, 0.5 linear: sRGB 1.055 · 0.5^(1/2.4) − 0.055 = 0.7354, 188.
const half = 188;

/// An orthographic camera 5 behind the origin, looking along +z, 32 pixels to the unit: 64 pixels
/// show 2 units, x and y from -1 to 1.
const front_camera: engine.camera.Camera = .{ .orthographic = .init(.{
    .projection = .{ .fixed_scale = 32 },
    .near = 0,
    .far = 10,
    .transform = .{ .position = .{ .x = 0, .y = 0, .z = -5 } },
}) };

test "a quad faces the camera upright, its texels times the ambient, through a hardware-sRGB output" {
    try expectQuadScene(.r8g8b8a8_srgb);
}

test "a quad faces the camera upright, its texels times the ambient, through a shader-encoded output" {
    // The post pass encodes in its shader for a unorm output; both must match the same image.
    try expectQuadScene(.r8g8b8a8_unorm);
}

fn expectQuadScene(output_format: Gpu.Format.Color) !void {
    var stage: Stage = try .init();
    defer stage.deinit();
    const quad = try stage.addMesh("quad", .{ .material = .{ .base_color_texture = 0 } });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = quad }, place(0, 0, 0, 1, 1));
    const pixels = try scene.renderAndRead(group, front_camera, output_format);

    // The unit quad covers pixels 16 to 47 each way. Its top-left quadrant is the texture's top-left
    // texel, red, at half the light: the image is upright and unmirrored.
    try expectPixels(pixels, &.{
        .{ .x = 20, .y = 20, .rgba = .{ half, 0, 0, 255 } },
        .{ .x = 44, .y = 20, .rgba = .{ 0, half, 0, 255 } },
        .{ .x = 20, .y = 44, .rgba = .{ 0, 0, half, 255 } },
        .{ .x = 44, .y = 44, .rgba = .{ half, half, half, 255 } },
        .{ .x = 4, .y = 4, .rgba = clear },
        .{ .x = 60, .y = 32, .rgba = clear },
    });
    try reference.expect(std.testing.allocator, size, pixels, reference_path);
}

test "a single-sided quad seen from behind is culled, a double-sided one drawn, a mirrored one drawn mirrored" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const single = try stage.addMesh("single", .{ .material = .{ .base_color_texture = 0 } });
    const double = try stage.addMesh("double", .{ .material = .{ .base_color_texture = 0, .double_sided = true } });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
    // Three half-unit quads, 16 pixels each, centered at x = -0.6, 0 and 0.6 (pixels 4..19, 24..39 and
    // 43..58): the first two turned half round about +y, their backs to the camera.
    const turned = math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi);
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = single }, placeTurned(-0.6, turned));
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = double }, placeTurned(0, turned));
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = single }, place(0.6, 0, 0, -0.5, 0.5));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);

    try expectPixels(pixels, &.{
        // Its back to the camera and single-sided: not drawn.
        .{ .x = 8, .y = 28, .rgba = clear },
        .{ .x = 16, .y = 36, .rgba = clear },
        // Double-sided, seen from behind: its texture seen through, so its top-left is the texture's
        // top-right, green.
        .{ .x = 27, .y = 28, .rgba = .{ 0, 255, 0, 255 } },
        .{ .x = 36, .y = 28, .rgba = .{ 255, 0, 0, 255 } },
        // Single-sided and mirrored in x, facing the camera: drawn, its triangles turned round with it,
        // and its texture mirrored — green top-left.
        .{ .x = 47, .y = 28, .rgba = .{ 0, 255, 0, 255 } },
        .{ .x = 55, .y = 36, .rgba = .{ 0, 0, 255, 255 } },
    });
}

test "a masked material shows the clear where its alpha is below the cutoff" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const holed = try stage.addMesh("holed", .{
        .material = .{ .base_color_texture = 0, .alpha = .mask, .alpha_cutoff = 0.5 },
        // The red texel transparent, the rest as they were.
        .textures = &.{.{ .texels = .{ .{ 255, 0, 0, 0 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 255, 255 } } }},
    });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = holed }, place(0, 0, 0, 1, 1));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    try expectPixels(pixels, &.{
        .{ .x = 20, .y = 20, .rgba = clear },
        .{ .x = 44, .y = 20, .rgba = .{ 0, 255, 0, 255 } },
        .{ .x = 44, .y = 44, .rgba = .{ 255, 255, 255, 255 } },
    });
}

test "at four samples an edge inside a pixel covers its share of it, at one the pixel is the quad's or the clear's" {
    // White quads from an edge inside pixel 16 to x = 48. A pixel's four samples sit at x 0.375, 0.875,
    // 0.125 and 0.625 into it, on either backend. An edge at 16.5 leaves two of them inside: the pixel
    // is the clear and white averaged, 0.55 linear, sRGB 1.055 · 0.55^(1/2.4) − 0.055 = 0.7674, 196. An
    // edge at 16.3 leaves three: 0.775 linear, 0.8937, 228. At one sample, the pixel's center, 16.5, is
    // inside the second and the pixel white.
    const edges = [_]struct { at: f32, samples: Gpu.Samples, rgba: [4]u8 }{
        .{ .at = 16.5, .samples = .four, .rgba = .{ 196, 196, 196, 255 } },
        .{ .at = 16.3, .samples = .four, .rgba = .{ 228, 228, 228, 255 } },
        .{ .at = 16.3, .samples = .one, .rgba = .{ 255, 255, 255, 255 } },
    };
    for (edges) |edge| {
        var stage: Stage = try .init();
        defer stage.deinit();
        stage.options.samples = edge.samples;
        const white = try stage.addMesh("white", .{ .material = .{ .base_color = .{ 1, 1, 1, 1 } }, .textures = &.{} });
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
        // 32 pixels to the unit from x = -1 at pixel 0.
        const left = (edge.at - 32) / 32;
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = white }, place((left + 0.5) / 2, 0, 0, 0.5 - left, 1));
        const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
        expectPixels(pixels, &.{
            .{ .x = 15, .y = 32, .rgba = clear },
            .{ .x = 16, .y = 32, .rgba = edge.rgba },
            .{ .x = 17, .y = 32, .rgba = .{ 255, 255, 255, 255 } },
        }) catch |err| {
            std.debug.print("an edge at {d}, {t}\n", .{ edge.at, edge.samples });
            return err;
        };
    }
}

test "at four samples a masked material's cut edge covers its share of a pixel, at one it is cut whole" {
    // Opaque on the right, transparent on the left, filtered linearly: across the quad the alpha rises
    // from 0 at u = 0.25 to 1 at 0.75, 1/16 a pixel. At a pixel's center, u = (x + 0.5 − 16) / 32, so
    // pixel 31 has 0.469, 32 0.531 and 33 0.563. Cut at 0.515625, pixel 31 is below and 32 above it: at
    // one sample the clear and white. At four the alpha is sharpened to (a − cutoff) · 16 + 0.5 — below
    // nothing for 31, 0.75 for 32 and past 1 for 33 — so 31 is the clear, 33 white, and 32 between.
    for ([_]Gpu.Samples{ .one, .four }) |samples| {
        var stage: Stage = try .init();
        defer stage.deinit();
        stage.options.samples = samples;
        const cut = try stage.addMesh("cut", .{
            .material = .{ .base_color_texture = 0, .alpha = .mask, .alpha_cutoff = 0.515625 },
            .textures = &.{.{ .texels = .{ .{ 255, 255, 255, 0 }, .{ 255, 255, 255, 255 }, .{ 255, 255, 255, 0 }, .{ 255, 255, 255, 255 } }, .filter = .linear }},
        });
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = cut }, place(0, 0, 0, 1, 1));
        const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
        const white = [4]u8{ 255, 255, 255, 255 };
        try expectPixels(pixels, &.{
            .{ .x = 31, .y = 32, .rgba = clear },
            .{ .x = 33, .y = 32, .rgba = white },
        });
        const edge = pixelAt(pixels, 32);
        switch (samples) {
            .one => try expectColor(white, edge),
            .four => if (!(edge[0] > clear[0] + 10 and edge[0] < 255 - 10)) {
                std.debug.print("the cut edge is {any}, between {any} and white\n", .{ edge, clear });
                return error.TestUnexpectedPixel;
            },
        }
    }
}

test "through a perspective camera the nearer of two quads covers the farther, whichever was added first" {
    for ([_]bool{ false, true }) |near_first| {
        var stage: Stage = try .init();
        defer stage.deinit();
        const red = try stage.addMesh("red", .{ .material = .{ .base_color = .{ 1, 0, 0, 1 } }, .textures = &.{} });
        const blue = try stage.addMesh("blue", .{ .material = .{ .base_color = .{ 0, 0, 1, 1 } }, .textures = &.{} });
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
        // A 90° view from the origin along +z: x / z = ±1 at the edges, 32 pixels to each side. The
        // blue quad, 1 wide at z = 2, spans x / z = ±0.25: pixels 24 to 40. The red one, 0.5 wide at
        // z = 1 and moved 0.25 right, spans 0 to 0.5: pixels 32 to 48 — in front of blue's right half.
        const red_placement = place(0.25, 0, 1, 0.5, 0.5);
        const blue_placement = place(0, 0, 2, 1, 1);
        if (near_first) {
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = red }, red_placement);
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = blue }, blue_placement);
        } else {
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = blue }, blue_placement);
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = red }, red_placement);
        }
        const camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0 } }) };
        const pixels = try scene.renderAndRead(group, camera, .r8g8b8a8_srgb);
        try expectPixels(pixels, &.{
            .{ .x = 28, .y = 32, .rgba = .{ 0, 0, 255, 255 } },
            .{ .x = 36, .y = 32, .rgba = .{ 255, 0, 0, 255 } },
            .{ .x = 44, .y = 32, .rgba = .{ 255, 0, 0, 255 } },
            .{ .x = 4, .y = 4, .rgba = clear },
        });
    }
}

// A quad whose simpler level is its lower left triangle alone, straying 0.1: through a 90° view a unit at
// depth d spans 32 / d pixels, so its deviation spans 3.2 / d — past one pixel at 2, within it at 5. The
// upper right of the quad shows which level is drawn: its green texel at the full surface, the clear at
// the simpler. A caster's shadow takes the level the camera chose, which the counts say.
test "a mesh near the camera is drawn whole, and far away at a simpler level, its shadow at the same" {
    for ([_]struct { z: f32, triangles: u64, upper_right: Probe, lower_left: Probe }{
        // 16 pixels wide at 2: its upper right at (0.35, 0.35) is pixel (37, 26).
        .{ .z = 2, .triangles = 2, .upper_right = .{ .x = 37, .y = 26, .rgba = .{ 0, 255, 0, 255 } }, .lower_left = .{ .x = 26, .y = 37, .rgba = .{ 0, 0, 255, 255 } } },
        // 6.4 pixels wide at 5: (0.39, 0.39) is pixel (34, 29), and (−0.23, −0.23) pixel (30, 33).
        .{ .z = 5, .triangles = 1, .upper_right = .{ .x = 34, .y = 29, .rgba = clear }, .lower_left = .{ .x = 30, .y = 33, .rgba = .{ 0, 0, 255, 255 } } },
    }) |case| {
        var stage: Stage = try .init();
        defer stage.deinit();
        const quad = try stage.addMesh("quad", .{ .material = .{ .base_color_texture = 0 }, .simpler = .{ .indices = &.{ 0, 1, 3 }, .deviation = 0.1 } });
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = quad }, place(0, 0, case.z, 1, 1));
        // Shining along the view, it lights nothing the ambient has not, and casts the quad's shadow.
        var light, const placement = sun(.{ .x = 0, .y = 0, .z = 1 });
        light.intensity = 0;
        light.kind = .{ .directional = .{ .shadow = .{ .distance = 20 } } };
        _ = try scene.renderer.addLight(group, light, placement);
        const camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0 } }) };
        const pixels = try scene.renderAndRead(group, camera, .r8g8b8a8_srgb);
        try expectPixels(pixels, &.{ case.upper_right, case.lower_left });
        const stats = try scene.renderer.readStats();
        try std.testing.expectEqual(case.triangles, stats.counts.forward.triangles);
        try std.testing.expectEqual(case.triangles, stats.counts.shadow.triangles);
    }
}

test "colored by triangles, each triangle is one flat color, not its neighbor's" {
    // The quad seen square on: its lower right triangle (0, 1, 2), right of the diagonal x + y = 63, and
    // its upper left (2, 3, 0). Each faces along the view, so is unshaded and one color throughout.
    var stage: Stage = try .init();
    defer stage.deinit();
    const quad = try stage.addMesh("quad", .{ .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setColoring(.triangles);
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = quad }, place(0, 0, 0, 1, 1));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    const lower_right = pixels[(40 * size.width + 40) * 4 ..][0..4].*;
    const upper_left = pixels[(20 * size.width + 20) * 4 ..][0..4].*;
    try expectPixels(pixels, &.{
        .{ .x = 44, .y = 30, .rgba = lower_right },
        .{ .x = 46, .y = 46, .rgba = lower_right },
        .{ .x = 24, .y = 34, .rgba = upper_left },
        .{ .x = 17, .y = 17, .rgba = upper_left },
    });
    if (reference.withinTolerance(&lower_right, &upper_left)) {
        std.debug.print("both triangles are {any}\n", .{lower_right});
        return error.TestUnexpectedPixel;
    }
}

test "colored by clusters, a submesh drawn by its levels is one color at a level and another at the next" {
    // The quad and its simpler level of the test above: drawn whole at 2, pixels 24 to 40, its two
    // triangles — either side of x + y = 63 — one color, its level's, not each triangle's; and at its
    // simpler level at 5, another.
    var whole: [4]u8 = undefined;
    for ([_]struct { z: f32, probes: [2][2]usize }{
        .{ .z = 2, .probes = .{ .{ 37, 30 }, .{ 27, 30 } } },
        .{ .z = 5, .probes = .{ .{ 30, 33 }, .{ 30, 33 } } },
    }) |case| {
        var stage: Stage = try .init();
        defer stage.deinit();
        const quad = try stage.addMesh("quad", .{ .textures = &.{}, .simpler = .{ .indices = &.{ 0, 1, 3 }, .deviation = 0.1 } });
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        scene.renderer.setColoring(.clusters);
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = quad }, place(0, 0, case.z, 1, 1));
        const camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0 } }) };
        const pixels = try scene.renderAndRead(group, camera, .r8g8b8a8_srgb);
        const first = pixels[(case.probes[0][1] * size.width + case.probes[0][0]) * 4 ..][0..4].*;
        try expectPixels(pixels, &.{.{ .x = case.probes[1][0], .y = case.probes[1][1], .rgba = first }});
        if (case.z == 2) {
            whole = first;
        } else if (reference.withinTolerance(&first, &whole)) {
            std.debug.print("both levels are {any}\n", .{first});
            return error.TestUnexpectedPixel;
        }
    }
}

// At a bound of no pixels the fixtures' sphere is drawn by its leaves, about 37 pixels across through
// the sphere camera — four triangles to a pixel — and at one sample, each pixel one triangle's color:
// colored by triangles, the color changes from nearly every pixel of its middle row to the next; by
// clusters, only where one cluster meets another — more than once, and far less often.
test "colored by clusters, a clustered sphere changes color only where its clusters meet" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const sphere = try stage.addFixtureSphere();
    stage.options.detail_pixels = 0;
    stage.options.samples = .one;
    var changes: [2]usize = .{ 0, 0 };
    for ([_]engine.renderer3d.Renderer3D.Coloring{ .triangles, .clusters }, &changes) |coloring, *changed| {
        var scene = try stage.open();
        defer scene.deinit();
        if (!drawsClusters(scene.backend.gpuContext())) return error.SkipZigTest;
        const group = try scene.renderer.createGroup();
        scene.renderer.setColoring(coloring);
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = sphere }, place(0, 0, 3, 1, 1));
        const pixels = try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb);
        const row = pixels[32 * size.width * 4 ..][0 .. size.width * 4];
        for (1..size.width) |x| {
            const left = row[(x - 1) * 4 ..][0..4];
            const right = row[x * 4 ..][0..4];
            if (std.mem.eql(u8, left, &clear) or std.mem.eql(u8, right, &clear)) continue;
            for (0..3) |c| if (@abs(@as(i16, left[c]) - right[c]) > 48) {
                changed.* += 1;
                break;
            };
        }
    }
    if (changes[1] < 2 or changes[1] * 3 > changes[0]) {
        std.debug.print("the middle row changes color {d} times by triangles and {d} by clusters\n", .{ changes[0], changes[1] });
        return error.TestUnexpectedPixel;
    }
}

// Lit scenes. Every one is dark but for its light — ambient 0 — and seen square on by the orthographic
// camera, so the view direction v is (0, 0, -1) everywhere, the quad's normal. The material is a
// dielectric (f0 0.04) unless it says, of roughness 1, so a = roughness² = 1: GGX's distribution is then
// 1/π whatever n·h, and the masking term 0.5 / (n·l + n·v). A light of intensity π cancels the 1/π of
// Lambert's diffuse. What a pixel shows is (diffuse + specular) · π · n·l, diffuse (1 − F) · base / π and
// specular F · masking / π.

/// A white dielectric, rough: what lit scenes draw on.
const white_rough: MeshLayout.Material = .{ .metallic = 0, .roughness = 1 };

/// A directional light of intensity π shining along `forward`.
fn sun(forward: math.Vec3f) struct { engine.renderer3d.light.Light, math.Mat4f } {
    return .{
        .{ .intensity = std.math.pi, .kind = .{ .directional = .{} } },
        (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = math.Quat.fromLookDirection(forward, .{ .x = 0, .y = 1, .z = 0 }) }).mat4(),
    };
}

fn renderLit(stage: *Stage, model: Model, light: struct { engine.renderer3d.light.Light, math.Mat4f }) ![4]u8 {
    const mesh = try stage.addMesh("lit", model);
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh }, place(0, 0, 0, 1, 1));
    _ = try scene.renderer.addLight(group, light[0], light[1]);
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    // The quad's center.
    return pixels[(32 * size.width + 32) * 4 ..][0..4].*;
}

test "a white dielectric square to a sun of π shows 0.97" {
    // l = v = n, so h = n and v·h = 1: F = f0 = 0.04; masking 0.5 / (1 + 1) = 0.25. Diffuse 0.96 / π,
    // specular 0.04 · 0.25 / π = 0.01 / π; times π · 1: 0.97, sRGB 0.9867, 252.
    var stage: Stage = try .init();
    defer stage.deinit();
    try expectColor(.{ 252, 252, 252, 255 }, try renderLit(&stage, .{ .material = white_rough, .textures = &.{} }, sun(.{ .x = 0, .y = 0, .z = 1 })));
}

test "a sun at 60° lights by the cosine of its angle" {
    // Shining along (sin 60°, 0, cos 60°), so l = (−0.866, 0, −0.5) and n·l = 0.5. h, halfway between l
    // and v, is 30° from v: v·h = 0.866, F = 0.04 + 0.96 · 0.134⁵ = 0.04004. Masking 0.5 / (0.5 + 1) = 1/3.
    // ((1 − F) + F / 3) · 0.5 = (0.95996 + 0.01335) · 0.5 = 0.48665, sRGB 0.7266, 185.
    var stage: Stage = try .init();
    defer stage.deinit();
    try expectColor(.{ 185, 185, 185, 255 }, try renderLit(&stage, .{ .material = white_rough, .textures = &.{} }, sun(.{ .x = 0.8660254, .y = 0, .z = 0.5 })));
}

test "a metal reflects in its base color and diffuses nothing" {
    // Metallic 1: diffuse is 0 and f0 is the base color, (1, 0.5, 0). Square on, F = f0, masking 0.25:
    // specular f0 · 0.25 / π, times π — red 0.25, sRGB 0.5371, 137; green 0.125, sRGB 0.3886, 99. A
    // diffuse term would add (1 − 0.5) · 0.5 = 0.25 to green, 164.
    var stage: Stage = try .init();
    defer stage.deinit();
    try expectColor(.{ 137, 99, 0, 255 }, try renderLit(&stage, .{ .material = .{ .base_color = .{ 1, 0.5, 0, 1 }, .metallic = 1, .roughness = 1 }, .textures = &.{} }, sun(.{ .x = 0, .y = 0, .z = 1 })));
}

test "a point light falls off with the square of its distance, to nothing at its range" {
    // Of intensity 4π, 2 in front of the quad: 4π / 2² = π on it, square on — 0.97 as the sun gives, 252,
    // its window (1 − (d² / r²)²)² at a range of 100 being 1 to six places.
    var stage: Stage = try .init();
    defer stage.deinit();
    const near = (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = -2 } }).mat4();
    try expectColor(.{ 252, 252, 252, 255 }, try renderLit(&stage, .{ .material = white_rough, .textures = &.{} }, .{ .{ .intensity = 4 * std.math.pi, .kind = .{ .point = .{ .range = 100 } } }, near }));
    // Its range 1.9: the quad, 2 away, is past it, and black.
    var past: Stage = try .init();
    defer past.deinit();
    try expectColor(.{ 0, 0, 0, 255 }, try renderLit(&past, .{ .material = white_rough, .textures = &.{} }, .{ .{ .intensity = 4 * std.math.pi, .kind = .{ .point = .{ .range = 1.9 } } }, near }));
}

/// A normal texture whose every texel leans (0.6, 0, 0.8): toward +u, which is +x on the quad.
/// Encoded (n + 1) / 2: (204, 128, 230), linear.
/// A white rough quad over the whole view, dark but for `lights`, each at `placement` — read back.
fn renderLights(stage: *Stage, lights: []const struct { engine.renderer3d.light.Light, math.Mat4f }) ![]const u8 {
    const mesh = try stage.addMesh("lit", .{ .material = white_rough, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh }, place(0, 0, 0, 2, 2));
    for (lights) |light| _ = try scene.renderer.addLight(group, light[0], light[1]);
    return std.testing.allocator.dupe(u8, try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb));
}

// Each fragment shades the lights its cluster lists: a light dropped from a list, or a list read short,
// draws less than the sum. Sixty-four lights at one place sum to one of their whole intensity.
test "sixty-four point lights at one place draw as one of their whole intensity" {
    var one_stage: Stage = try .init();
    defer one_stage.deinit();
    const near = (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = -2 } }).mat4();
    const one = try renderLights(&one_stage, &.{.{ .{ .intensity = 4 * std.math.pi, .kind = .{ .point = .{ .range = 100 } } }, near }});
    defer std.testing.allocator.free(one);
    var many_stage: Stage = try .init();
    defer many_stage.deinit();
    var lights: [64]struct { engine.renderer3d.light.Light, math.Mat4f } = undefined;
    for (&lights) |*light| light.* = .{ .{ .intensity = std.math.pi / 16.0, .kind = .{ .point = .{ .range = 100 } } }, near };
    const many = try renderLights(&many_stage, &lights);
    defer std.testing.allocator.free(many);
    // The center as the single light's test derives it: 252.
    try expectColor(.{ 252, 252, 252, 255 }, many[(32 * size.width + 32) * 4 ..][0..4].*);
    for (0..size.width * size.height) |pixel| try expectColor(one[pixel * 4 ..][0..4].*, many[pixel * 4 ..][0..4].*);
}

// A light whose reach is centered on a corner of four tiles, the quad it lights on the boundary of two
// slices, is listed in every cluster round it: a cluster without it would leave its quarter of the
// light's circle black. Tiles are 4 pixels wide and 64 / 9 tall; the light, over pixel (32, 28.44) —
// world (0, 0.111), 0.0826 in front of the quad — reaches it in a circle of about 9 pixels. An
// orthographic view slices depth evenly from 0 to where the light reaches, 5.2174 — 24 slices of
// 0.2174 — so the quad, 5 from the eye, is on the boundary between the 23rd and the 24th. Pixels 29 and
// 34 are 2.5 either side of the corner's column, so each row's two read alike; rows 25 and 31 are
// either side of its row, so both are lit.
test "a light centered on a corner of four tiles and on a slice boundary lights all four quarters round it" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const at = (math.Transform3D{ .position = .{ .x = 0, .y = 1.0 - 28.444 / 32.0, .z = -0.0826 } }).mat4();
    const pixels = try renderLights(&stage, &.{.{ .{ .intensity = 0.05, .kind = .{ .point = .{ .range = 0.3 } } }, at }});
    defer std.testing.allocator.free(pixels);
    for ([_]usize{ 25, 31 }) |row| {
        const left = pixels[(row * size.width + 29) * 4 ..][0..4].*;
        if (left[0] < 32) {
            std.debug.print("row {d} is {any}, not lit\n", .{ row, left });
            return error.TestUnexpectedPixel;
        }
        try expectColor(left, pixels[(row * size.width + 34) * 4 ..][0..4].*);
    }
    // Past its reach, the dark.
    try expectColor(.{ 0, 0, 0, 255 }, pixels[(28 * size.width + 46) * 4 ..][0..4].*);
}

// A fragment looks its lights up in its own slice of depth: one a slice off lists other lights. A light
// far behind the quad, reaching nowhere near it, stretches the slices to 21 from the eye — 0.875 each —
// so the quad, at 5, is in the sixth, and the light in front of it reaches that slice alone. The quad is
// lit by it as it is without the far light.
test "a fragment finds the lights of its own slice when the slices reach far past it" {
    const front = (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = -0.1 } }).mat4();
    const behind = (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 15 } }).mat4();
    const near_light: struct { engine.renderer3d.light.Light, math.Mat4f } = .{ .{ .intensity = 0.05, .kind = .{ .point = .{ .range = 0.3 } } }, front };
    var alone_stage: Stage = try .init();
    defer alone_stage.deinit();
    const alone = try renderLights(&alone_stage, &.{near_light});
    defer std.testing.allocator.free(alone);
    var stretched_stage: Stage = try .init();
    defer stretched_stage.deinit();
    const stretched = try renderLights(&stretched_stage, &.{ near_light, .{ .{ .intensity = 1, .kind = .{ .point = .{ .range = 1 } } }, behind } });
    defer std.testing.allocator.free(stretched);
    const center = (32 * size.width + 32) * 4;
    if (stretched[center] < 32) return error.TestUnexpectedPixel;
    for (0..size.width * size.height) |pixel| try expectColor(alone[pixel * 4 ..][0..4].*, stretched[pixel * 4 ..][0..4].*);
}

const leaning_normals: Model.Texture = .{ .texels = @splat(.{ 204, 128, 230, 255 }), .color_space = .linear };

test "a normal-mapped quad is lit by the normal its texture gives, from either side" {
    // The texture's normal is (0.6, 0, 0.8) in the quad's frame: tangent +x, green up the image +y, the
    // normal −z — so (0.6, 0, −0.8) in the world.
    //
    // Lit from the right, l = (0.6, 0, −0.8), the normal itself: n·l = 1, n·v = 0.8. h is
    // (0.316, 0, −0.949), v·h = 0.949, F = 0.04 to six places. Masking 0.5 / (1 + 0.8) = 0.2778.
    // (0.96 + 0.04 · 0.2778) · 1 = 0.9711, sRGB 0.9872, 252. Flat, the same light gives n·l = 0.8: masking
    // 0.5 / 1.8, (0.96 + 0.0111) · 0.8 = 0.7769, sRGB 0.8947, 228 — so 252 says the texture bent it.
    var right: Stage = try .init();
    defer right.deinit();
    const mapped: Model = .{ .material = .{ .metallic = 0, .roughness = 1, .normal_texture = 0 }, .textures = &.{leaning_normals} };
    try expectColor(.{ 252, 252, 252, 255 }, try renderLit(&right, mapped, sun(.{ .x = -0.6, .y = 0, .z = 0.8 })));
    var flat: Stage = try .init();
    defer flat.deinit();
    try expectColor(.{ 228, 228, 228, 255 }, try renderLit(&flat, .{ .material = white_rough, .textures = &.{} }, sun(.{ .x = -0.6, .y = 0, .z = 0.8 })));
    // From the left, l = (−0.6, 0, −0.8): n·l = −0.36 + 0.64 = 0.28 (0.282 through the texel's bytes),
    // masking 0.5 / (0.28 + 0.8) = 0.463, (0.96 + 0.0185) · 0.282 = 0.276, sRGB 0.562, 143.
    var left: Stage = try .init();
    defer left.deinit();
    try expectColor(.{ 143, 143, 143, 255 }, try renderLit(&left, mapped, sun(.{ .x = 0.6, .y = 0, .z = 0.8 })));
}

test "occlusion darkens the ambient" {
    // No light but an ambient of 1, and an occlusion texture of 128 (0.502, linear) at full strength:
    // white times 0.502, sRGB 0.7365, 188.
    var stage: Stage = try .init();
    defer stage.deinit();
    const mesh = try stage.addMesh("occluded", .{ .material = .{ .occlusion_texture = 0 }, .textures = &.{.{ .texels = @splat(.{ 128, 128, 128, 255 }), .color_space = .linear }} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh }, place(0, 0, 0, 1, 1));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    try expectColor(.{ 188, 188, 188, 255 }, pixels[(32 * size.width + 32) * 4 ..][0..4].*);
}

/// A detail map's color: columns of 64 and 191, linear — 0.251 and 0.749 — whose average, its last mip
/// level made in linear light, is 0.5 to the byte: 128, 0.502. Each over the average is 0.5 and 1.492.
const detail_columns: Model.Texture = .{ .texels = .{ .{ 64, 64, 64, 255 }, .{ 191, 191, 191, 255 }, .{ 64, 64, 64, 255 }, .{ 191, 191, 191, 255 } }, .color_space = .linear };

/// `model` at the origin under an ambient of 0.5 and nothing else, its detail map `detail_map`, read
/// back. The quad faces −z, so the detail is projected along z: at half a unit a repeat, its left
/// column covers pixels 16 to 23 and 32 to 39, its right one 24 to 31 and 40 to 47.
fn renderDetailed(stage: *Stage, model: Model, detail_map: engine.renderer3d.mesh.DetailMap) ![]const u8 {
    const mesh = try stage.addMesh("detailed", model);
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh, .detail_map = detail_map }, place(0, 0, 0, 1, 1));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    return try stage.arena.allocator().dupe(u8, pixels);
}

test "a detail map multiplies a mesh with no texture by its color over its average" {
    // White at half the light, times 0.5 and 1.492: 0.25, sRGB 137, and 0.746, sRGB 224.
    var stage: Stage = try .init();
    defer stage.deinit();
    const columns = try stage.addTexture("columns", detail_columns);
    const pixels = try renderDetailed(&stage, .{ .textures = &.{} }, .{ .color = columns, .size = 0.5 });
    try expectPixels(pixels, &.{
        .{ .x = 20, .y = 32, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 28, .y = 32, .rgba = .{ 224, 224, 224, 255 } },
        .{ .x = 36, .y = 32, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 44, .y = 32, .rgba = .{ 224, 224, 224, 255 } },
        .{ .x = 4, .y = 32, .rgba = clear },
    });
}

test "a detail map is laid across the mesh's own space, turning with it" {
    // Turned a quarter about z, the mesh's +x is the world's +y: its columns are rows, the left one —
    // the mesh's x from −0.5 — from the bottom, rows 40 to 47 and 24 to 31.
    var stage: Stage = try .init();
    defer stage.deinit();
    const columns = try stage.addTexture("columns", detail_columns);
    const mesh = try stage.addMesh("detailed", .{ .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } });
    const turned = (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = math.Quat.fromAxisAngle(.{ .x = 0, .y = 0, .z = 1 }, std.math.pi / 2.0) }).mat4();
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh, .detail_map = .{ .color = columns, .size = 0.5 } }, turned);
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{
        .{ .x = 32, .y = 44, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 32, .y = 36, .rgba = .{ 224, 224, 224, 255 } },
        .{ .x = 32, .y = 28, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 32, .y = 20, .rgba = .{ 224, 224, 224, 255 } },
    });
}

test "a detail map is projected by how its triangles face, not by their vertices' normals" {
    // The quad faces −z, its vertices' normals +x, as a scanned mesh's smoothed normals stray from a
    // steep face. Projected along x, the quad is one line of the detail, (z, −y) at z = 0, drawn as one
    // column's color; projected along z, as its face says, its columns show as on a quad whose normals
    // agree.
    var stage: Stage = try .init();
    defer stage.deinit();
    const columns = try stage.addTexture("columns", detail_columns);
    const pixels = try renderDetailed(&stage, .{ .textures = &.{}, .normal = .{ 1, 0, 0 } }, .{ .color = columns, .size = 0.5 });
    try expectPixels(pixels, &.{
        .{ .x = 20, .y = 32, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 28, .y = 32, .rgba = .{ 224, 224, 224, 255 } },
        .{ .x = 36, .y = 32, .rgba = .{ 137, 137, 137, 255 } },
        .{ .x = 44, .y = 32, .rgba = .{ 224, 224, 224, 255 } },
    });
}

test "a detail map adds only what is finer than the mesh's texels, and nothing at no strength" {
    // The quad's texture is 2 texels to the unit and the detail's 4: a mesh texel spans 2 detail texels,
    // the detail's mip level 1 — its average — so the red quadrant is red at half the light times 0.5
    // and 1.492, as on a mesh with no texture.
    var finer: Stage = try .init();
    defer finer.deinit();
    const columns = try finer.addTexture("columns", detail_columns);
    const textured: Model = .{ .material = .{ .base_color_texture = 0 } };
    try expectPixels(try renderDetailed(&finer, textured, .{ .color = columns, .size = 0.5 }), &.{
        .{ .x = 20, .y = 20, .rgba = .{ 137, 0, 0, 255 } },
        .{ .x = 28, .y = 20, .rgba = .{ 224, 0, 0, 255 } },
    });
    // Repeating every 4 units, a detail texel spans 4 of the mesh's: it adds nothing the mesh's texture
    // does not show, and the quadrant is red at half the light.
    var coarser: Stage = try .init();
    defer coarser.deinit();
    const wide = try coarser.addTexture("columns", detail_columns);
    try expectPixels(try renderDetailed(&coarser, textured, .{ .color = wide, .size = 4 }), &.{
        .{ .x = 20, .y = 20, .rgba = .{ half, 0, 0, 255 } },
        .{ .x = 28, .y = 20, .rgba = .{ half, 0, 0, 255 } },
    });
    var none: Stage = try .init();
    defer none.deinit();
    const unused = try none.addTexture("columns", detail_columns);
    try expectPixels(try renderDetailed(&none, textured, .{ .color = unused, .size = 0.5, .strength = 0 }), &.{
        .{ .x = 20, .y = 20, .rgba = .{ half, 0, 0, 255 } },
        .{ .x = 28, .y = 20, .rgba = .{ half, 0, 0, 255 } },
    });
}

/// An 8 by 8 linear page of no pattern a level of it repeats: each channel of each texel its own value
/// in 28 to 227, away from black, which a color over its average would divide by.
fn makeScatteredPage() [64][4]u8 {
    var page: [64][4]u8 = undefined;
    for (&page, 0..) |*texel, at| {
        for (texel[0..3], 0..) |*channel, c| channel.* = @intCast((at * 37 + c * 91 + (at * at) % 23 * 53) % 200 + 28);
        texel[3] = 255;
    }
    return page;
}

/// `page`, of `side` texels, a mip level down: each texel the average of four, to the nearest byte, as
/// the baker makes an opaque linear texture's levels.
fn averageLevel(comptime side: usize, page: [side * side][4]u8) [side * side / 4][4]u8 {
    var level: [side * side / 4][4]u8 = undefined;
    for (0..side / 2) |y| for (0..side / 2) |x| for (0..4) |c| {
        var sum: f32 = 0;
        for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
            sum += @floatFromInt(page[(y * 2 + dy) * side + x * 2 + dx][c]);
        };
        level[y * side / 2 + x][c] = @intFromFloat(@round(sum / 4));
    };
    return level;
}

test "a mesh whose texture is its detail's own mip level is drawn as the detail's whole texture" {
    // A detail of one repeat across the quad, 8 texels to the unit, over a texture of 2: each mesh texel
    // spans 4 detail texels, the detail's level 2, and the mesh's texture is that level — so the color
    // over its average restores the detail exactly, and the quad is drawn as one textured with the whole
    // page. Projected along z from the quad's center, the detail's page runs from its middle: the page
    // the quad shows is the detail's rolled by half each way.
    // Laid square to each of the mesh's axes and turned back to face the camera, the quad is read through
    // each projection, which shows it alike.
    const detail_page = makeScatteredPage();
    var shown: [64][4]u8 = undefined;
    for (&shown, 0..) |*texel, at| texel.* = detail_page[((at / 8 + 4) % 8) * 8 + (at % 8 + 4) % 8];
    const level = averageLevel(4, averageLevel(8, shown));
    var stage: Stage = try .init();
    defer stage.deinit();
    const arena = stage.arena.allocator();
    const detail = try stage.addTexture("scattered", .{ .page = .{ .side = 8, .texels = &detail_page }, .color_space = .linear });
    var coarse: std.enums.EnumArray(Model.Axis, asset.MeshHandle) = undefined;
    for (std.enums.values(Model.Axis)) |axis| coarse.set(axis, try stage.addMesh(try std.fmt.allocPrint(arena, "coarse_{t}", .{axis}), .{
        .material = .{ .base_color_texture = 0 },
        .textures = &.{.{ .page = .{ .side = 2, .texels = &level }, .color_space = .linear }},
        .square_to = axis,
    }));
    const whole = try stage.addMesh("whole", .{ .material = .{ .base_color_texture = 0 }, .textures = &.{.{ .page = .{ .side = 8, .texels = &shown }, .color_space = .linear }} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } });
    const shown_whole = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = whole }, place(0, 0, 0, 1, 1));
    const expected = try arena.dupe(u8, try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb));
    scene.renderer.remove(.{ .mesh = shown_whole });
    // Each detail texel's middle, 4 pixels apart from pixel 18.
    var probes: [64]Probe = undefined;
    for (&probes, 0..) |*probe, at| {
        const x = 18 + (at % 8) * 4;
        const y = 18 + (at / 8) * 4;
        probe.* = .{ .x = x, .y = y, .rgba = expected[(y * size.width + x) * 4 ..][0..4].* };
    }
    for (std.enums.values(Model.Axis)) |axis| {
        const detailed = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = coarse.get(axis), .detail_map = .{ .color = detail } }, axis.facingFront());
        defer scene.renderer.remove(.{ .mesh = detailed });
        try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &probes);
    }
}

test "a detail map adds nothing where a pixel spans more than the mesh's texel" {
    // The mesh's texture is 64 texels across a quad of 32 pixels, half a pixel each, and an even gray of
    // 128, 0.502. The detail repeats every sixteenth of a unit, 8 texels: 2 to a mesh texel, 4 to a
    // pixel. Taken against itself at the mesh texel's level, 1, it would lay that level's pattern over
    // the gray — its level 2, which the pixel reads, over level 1; at the pixel's it is its own level
    // over itself, and the quad is the gray at half the light, 0.251, sRGB 137, everywhere — laid square
    // to each of the mesh's axes and turned back to face the camera, read through each projection.
    const detail_page = makeScatteredPage();
    const gray: [4096][4]u8 = @splat(.{ 128, 128, 128, 255 });
    var stage: Stage = try .init();
    defer stage.deinit();
    const detail = try stage.addTexture("scattered", .{ .page = .{ .side = 8, .texels = &detail_page }, .color_space = .linear });
    var fine: std.enums.EnumArray(Model.Axis, asset.MeshHandle) = undefined;
    for (std.enums.values(Model.Axis)) |axis| fine.set(axis, try stage.addMesh(try std.fmt.allocPrint(stage.arena.allocator(), "fine_{t}", .{axis}), .{
        .material = .{ .base_color_texture = 0 },
        .textures = &.{.{ .page = .{ .side = 64, .texels = &gray }, .color_space = .linear }},
        .square_to = axis,
    }));
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } });
    var probes: [64]Probe = undefined;
    for (&probes, 0..) |*probe, at| probe.* = .{ .x = 18 + (at % 8) * 4, .y = 18 + (at / 8) * 4, .rgba = .{ 137, 137, 137, 255 } };
    for (std.enums.values(Model.Axis)) |axis| {
        const detailed = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = fine.get(axis), .detail_map = .{ .color = detail, .size = 1.0 / 16.0 } }, axis.facingFront());
        defer scene.renderer.remove(.{ .mesh = detailed });
        try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &probes);
    }
}

test "a detail map's normals tilt the surface by their slope less their average" {
    // Columns of normals leaning right and standing up, (204, 128, 230) and (128, 128, 230): slopes of
    // 0.746 and 0.005 across, and 0.005 up the image, whose average (166, 128, 230) slopes 0.376 across.
    // Less it, ±0.371 across and nothing up: the normal (±0.348, 0, −0.938) in the world, the quad facing
    // −z with the detail's +u along +x.
    //
    // Lit from the right, l = (0.6, 0, −0.8), n·v = 0.938 and F = 0.04. Leaning right, n·l = 0.959:
    // masking 0.5 / (0.959 + 0.938) = 0.264, (0.96 + 0.04 · 0.264) · 0.959 = 0.930, sRGB 0.967, 247.
    // Leaning left, n·l = 0.542: masking 0.338, (0.96 + 0.0135) · 0.542 = 0.527, sRGB 0.752, 192. Not less
    // the average, the columns would be 252 and flat, 228.
    var stage: Stage = try .init();
    defer stage.deinit();
    const normals = try stage.addTexture("normals", .{ .texels = .{ .{ 204, 128, 230, 255 }, .{ 128, 128, 230, 255 }, .{ 204, 128, 230, 255 }, .{ 128, 128, 230, 255 } }, .color_space = .linear });
    const mesh = try stage.addMesh("detailed", .{ .material = white_rough, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh, .detail_map = .{ .normal = normals, .size = 0.5 } }, place(0, 0, 0, 1, 1));
    const light = sun(.{ .x = -0.6, .y = 0, .z = 0.8 });
    _ = try scene.renderer.addLight(group, light[0], light[1]);
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{
        .{ .x = 20, .y = 32, .rgba = .{ 247, 247, 247, 255 } },
        .{ .x = 28, .y = 32, .rgba = .{ 192, 192, 192, 255 } },
        .{ .x = 36, .y = 32, .rgba = .{ 247, 247, 247, 255 } },
        .{ .x = 44, .y = 32, .rgba = .{ 192, 192, 192, 255 } },
    });
}

test "a detail map repeating at no size or an infinite one is refused by name" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const columns = try stage.addTexture("columns", detail_columns);
    const mesh = try stage.addMesh("detailed", .{ .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    for ([_]f32{ 0, std.math.inf(f32) }) |bad| {
        try std.testing.expectError(error.DetailMapSizeInvalid, scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh, .detail_map = .{ .color = columns, .size = bad } }, place(0, 0, 0, 1, 1)));
        try std.testing.expectError(error.DetailMapSizeInvalid, scene.renderer.drawMesh(&scene.assets, .{ .mesh = mesh, .detail_map = .{ .color = columns, .size = bad } }, place(0, 0, 0, 1, 1)));
    }
}

test "a group's second directional light is refused by name, and one may be added once the first is gone" {
    var stage: Stage = try .init();
    defer stage.deinit();
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    const first = sun(.{ .x = 0, .y = 0, .z = 1 });
    const handle = try scene.renderer.addLight(group, first[0], first[1]);
    try std.testing.expectError(error.DirectionalLightRepeated, scene.renderer.addLight(group, first[0], first[1]));
    // Another group has its own.
    _ = try scene.renderer.addLight(try scene.renderer.createGroup(), first[0], first[1]);
    scene.renderer.remove(.{ .light = handle });
    _ = try scene.renderer.addLight(group, first[0], first[1]);
}

test "a mesh drawn for one frame is drawn as a kept one is, and is gone from the next" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const mesh = try stage.addMesh("quad", .{});
    var scene = try stage.open();
    defer scene.deinit();
    const kept_group = try scene.renderer.createGroup();
    _ = try scene.renderer.addMesh(kept_group, &scene.assets, .{ .mesh = mesh }, place(0.25, 0, 0, 1, 1));
    const kept = try std.testing.allocator.dupe(u8, try scene.renderAndRead(kept_group, front_camera, .r8g8b8a8_srgb));
    defer std.testing.allocator.free(kept);

    // An empty group, with the same quad drawn for the frame: the same picture, byte for byte.
    const empty = try scene.renderer.createGroup();
    try scene.renderer.drawMesh(&scene.assets, .{ .mesh = mesh }, place(0.25, 0, 0, 1, 1));
    try std.testing.expectEqualSlices(u8, kept, try scene.renderAndRead(empty, front_camera, .r8g8b8a8_srgb));
    // The next frame draws nothing of it: the clear wherever the quad was.
    try expectPixels(try scene.renderAndRead(empty, front_camera, .r8g8b8a8_srgb), &.{ .{ .x = 40, .y = 24, .rgba = clear }, .{ .x = 40, .y = 40, .rgba = clear } });
}

test "a line is as wide as asked in pixels and its color as given, through either output" {
    for ([_]Gpu.Format.Color{ .r8g8b8a8_srgb, .r8g8b8a8_unorm }) |format| {
        var stage: Stage = try .init();
        defer stage.deinit();
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        // From x = -0.5 to 0.5 at y = 0: pixels 16 to 48 across, half its width past each end, on the
        // row boundary at 32 — 4 pixels wide, rows 30 to 33. A gray of 0.5 linear is 188 encoded,
        // whichever does the encoding, and no tonemap touches it.
        try scene.renderer.drawLines(&.{.{ .from = .{ .x = -0.5, .y = 0, .z = 0 }, .to = .{ .x = 0.5, .y = 0, .z = 0 }, .color = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } }}, 4);
        const pixels = try scene.renderAndRead(group, front_camera, format);
        try expectPixels(pixels, &.{
            .{ .x = 32, .y = 30, .rgba = .{ half, half, half, 255 } },
            .{ .x = 32, .y = 33, .rgba = .{ half, half, half, 255 } },
            .{ .x = 15, .y = 31, .rgba = .{ half, half, half, 255 } },
            .{ .x = 49, .y = 32, .rgba = .{ half, half, half, 255 } },
            // A pixel past each edge: its center half a pixel and more outside, covered by nothing.
            .{ .x = 32, .y = 29, .rgba = clear },
            .{ .x = 32, .y = 34, .rgba = clear },
            .{ .x = 13, .y = 31, .rgba = clear },
            .{ .x = 50, .y = 31, .rgba = clear },
        });
        // Drawn for the frame alone.
        try expectPixels(try scene.renderAndRead(group, front_camera, format), &.{.{ .x = 32, .y = 31, .rgba = clear }});
    }
}

test "a line's edge inside a pixel covers its share of it, through either output" {
    for ([_]Gpu.Format.Color{ .r8g8b8a8_srgb, .r8g8b8a8_unorm }) |format| {
        var stage: Stage = try .init();
        defer stage.deinit();
        var scene = try stage.open();
        defer scene.deinit();
        const group = try scene.renderer.createGroup();
        // Two pixels wide, a quarter pixel above the row boundary at 32: rows 30.75 to 32.75. Row 30's
        // center is a quarter inside, so it is a quarter covered; row 32's three quarters; row 31 whole.
        // Blended over the clear in the output's own terms: an sRGB output blends linearly — 0.25 · 0.5
        // + 0.75 · 0.1 = 0.2, encoded 124, and 0.4, 170 — a unorm one the encoded values — 0.25 · 188 +
        // 0.75 · 89 = 114, and 163.
        try scene.renderer.drawLines(&.{.{ .from = .{ .x = -0.5, .y = 0.0078125, .z = 0 }, .to = .{ .x = 0.5, .y = 0.0078125, .z = 0 }, .color = .{ .r = 0.5, .g = 0.5, .b = 0.5, .a = 1 } }}, 2);
        const pixels = try scene.renderAndRead(group, front_camera, format);
        const quarter: u8, const three_quarters: u8 = if (format.isSrgb()) .{ 124, 170 } else .{ 114, 163 };
        expectPixels(pixels, &.{
            .{ .x = 32, .y = 29, .rgba = clear },
            .{ .x = 32, .y = 30, .rgba = .{ quarter, quarter, quarter, 255 } },
            .{ .x = 32, .y = 31, .rgba = .{ half, half, half, 255 } },
            .{ .x = 32, .y = 32, .rgba = .{ three_quarters, three_quarters, three_quarters, 255 } },
            .{ .x = 32, .y = 33, .rgba = clear },
        }) catch |err| {
            std.debug.print("through {t}\n", .{format});
            return err;
        };
    }
}

test "a line behind a quad is hidden where the quad is, and one in front of it shows" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const blue = try stage.addMesh("blue", .{ .material = .{ .base_color = .{ 0, 0, 1, 1 } }, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 1, .g = 1, .b = 1, .a = 1 } });
    // The quad at z = 0 over pixels 16 to 48; a green line behind it at z = 1, a quarter up — row 24 —
    // and a red one in front at z = -1, a quarter down — row 40 — both across the whole view.
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = blue }, place(0, 0, 0, 1, 1));
    try scene.renderer.drawLines(&.{
        .{ .from = .{ .x = -0.9, .y = 0.25, .z = 1 }, .to = .{ .x = 0.9, .y = 0.25, .z = 1 }, .color = .{ .r = 0, .g = 1, .b = 0, .a = 1 } },
        .{ .from = .{ .x = -0.9, .y = -0.25, .z = -1 }, .to = .{ .x = 0.9, .y = -0.25, .z = -1 }, .color = .{ .r = 1, .g = 0, .b = 0, .a = 1 } },
    }, 2);
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{
        .{ .x = 32, .y = 24, .rgba = .{ 0, 0, 255, 255 } },
        .{ .x = 8, .y = 24, .rgba = .{ 0, 255, 0, 255 } },
        .{ .x = 32, .y = 40, .rgba = .{ 255, 0, 0, 255 } },
        .{ .x = 8, .y = 40, .rgba = .{ 255, 0, 0, 255 } },
    });
}

test "a line from behind the eye is drawn from where it comes into view, not thrown across the screen" {
    var stage: Stage = try .init();
    defer stage.deinit();
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    // From a meter behind a 90° view at the origin to 3 ahead, 0.2 below it: in view it runs from the
    // bottom edge up to y / z = -0.2 / 3, about 2 pixels below the middle.
    try scene.renderer.drawLines(&.{.{ .from = .{ .x = 0, .y = -0.2, .z = -1 }, .to = .{ .x = 0, .y = -0.2, .z = 3 }, .color = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }}, 2);
    const camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 2.0 } }) };
    try expectPixels(try scene.renderAndRead(group, camera, .r8g8b8a8_srgb), &.{
        .{ .x = 32, .y = 40, .rgba = .{ 255, 0, 0, 255 } },
        .{ .x = 32, .y = 60, .rgba = .{ 255, 0, 0, 255 } },
        .{ .x = 32, .y = 28, .rgba = clear },
        .{ .x = 32, .y = 8, .rgba = clear },
    });
    // Slanting across from behind on the left to ahead on the right, at the eye's height: in view it is
    // the middle row from where it comes in, on the left edge, to x / z = 1 / 3 — about pixel 43 — two
    // pixels thick, and nothing above or below it.
    try scene.renderer.drawLines(&.{.{ .from = .{ .x = -1, .y = 0, .z = -1 }, .to = .{ .x = 1, .y = 0, .z = 3 }, .color = .{ .r = 1, .g = 0, .b = 0, .a = 1 } }}, 2);
    try expectPixels(try scene.renderAndRead(group, camera, .r8g8b8a8_srgb), &.{
        .{ .x = 4, .y = 31, .rgba = .{ 255, 0, 0, 255 } },
        .{ .x = 36, .y = 32, .rgba = .{ 255, 0, 0, 255 } },
        .{ .x = 4, .y = 26, .rgba = clear },
        .{ .x = 4, .y = 37, .rgba = clear },
        .{ .x = 50, .y = 32, .rgba = clear },
    });
}

test "a frame that fails draws nothing it recorded in the next" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const mesh = try stage.addMesh("quad", .{});
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    const gone = try scene.renderer.createGroup();
    scene.renderer.destroyGroup(gone);
    try scene.renderer.drawMesh(&scene.assets, .{ .mesh = mesh }, place(0, 0, 0, 1, 1));
    try std.testing.expectError(error.HandleStale, scene.renderAndRead(gone, front_camera, .r8g8b8a8_srgb));
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{.{ .x = 32, .y = 32, .rgba = clear }});
}

test "a light drawn for one frame lights it, and a sun drawn beside the group's own is refused by name" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const mesh = try stage.addMesh("lit", .{ .material = white_rough, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 } });
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = mesh }, place(0, 0, 0, 1, 1));
    // The head-on sun of "a white dielectric square to a sun of π shows 0.97", drawn for the frame.
    const head_on = sun(.{ .x = 0, .y = 0, .z = 1 });
    try scene.renderer.drawLight(head_on[0], head_on[1]);
    try std.testing.expectError(error.DirectionalLightRepeated, scene.renderer.drawLight(head_on[0], head_on[1]));
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{.{ .x = 32, .y = 32, .rgba = .{ 252, 252, 252, 255 } }});
    // Gone the next frame: the ambient's black.
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{.{ .x = 32, .y = 32, .rgba = .{ 0, 0, 0, 255 } }});
    // Beside a sun of the group's own, refused, and nothing of the frame kept.
    _ = try scene.renderer.addLight(group, head_on[0], head_on[1]);
    try scene.renderer.drawLight(head_on[0], head_on[1]);
    try std.testing.expectError(error.DirectionalLightRepeated, scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb));
    try expectPixels(try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb), &.{.{ .x = 32, .y = 32, .rgba = .{ 252, 252, 252, 255 } }});
}

// The shadow scene: a ground 2 a side at z = 0 filling the view, and a 0.4 occluder 1 in front of it at
// x = −0.5, both facing the camera, under a sun shining along (1, 0, 1)/√2 — so the occluder's shadow
// falls 1 to its right, x from 0.3 to 0.7. The map is 128 texels over the sphere around the view out to
// the shadow distance of 10: the camera's box, 2 by 2 by 10, radius √27 = 5.196, so a texel is
// 10.39 / 128 = 0.081 square to the sun, 0.081 / cos 45° = 0.115 along the ground. The normal offset,
// 1.5 texels square to the ground (0.122), meets the sun's 45° ray 0.122 further left: the shadow is
// 0.178 to 0.578, filtered over a texel either side — wholly shadowed from 0.293 to 0.463, wholly lit
// left of 0.063, in steps of a third between.
//
// Lit, the ground shows the ambient 0.2 plus the sun at 45°: n·l = 0.7071, h = (−0.383, 0, −0.924),
// v·h = 0.924, F = 0.04, masking 0.5 / 1.7071 = 0.2929, (0.96 + 0.0117) · 0.7071 = 0.6871; 0.8871, sRGB
// 0.9486, 242. In shadow, the ambient alone: 0.2, sRGB 0.4845, 124.
const lit_ground: [4]u8 = .{ 242, 242, 242, 255 };
const shadowed_ground: [4]u8 = .{ 124, 124, 124, 255 };

/// How the shadow scene is drawn: kept in its group, or each mesh and the sun drawn for the frame.
const Drawn = enum { kept, for_the_frame };

fn renderShadowScene(cast_shadows: bool, distance: f32) ![]const u8 {
    return renderShadowSceneDrawn(cast_shadows, distance, .kept);
}

fn renderShadowSceneDrawn(cast_shadows: bool, distance: f32, drawn: Drawn) ![]const u8 {
    var stage: Stage = try .init();
    defer stage.deinit();
    stage.options.shadow_map_size = 128;
    const plain = try stage.addMesh("plain", .{ .material = white_rough, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.2, .g = 0.2, .b = 0.2, .a = 1 } });
    var light, const placement = sun(math.Vector.normalize(math.Vec3f{ .x = 1, .y = 0, .z = 1 }));
    light.kind = .{ .directional = .{ .shadow = .{ .distance = distance } } };
    switch (drawn) {
        .kept => {
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = plain }, place(0, 0, 0, 2, 2));
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = plain, .cast_shadows = cast_shadows }, place(-0.5, 0, -1, 0.4, 0.4));
            _ = try scene.renderer.addLight(group, light, placement);
        },
        .for_the_frame => {
            try scene.renderer.drawMesh(&scene.assets, .{ .mesh = plain }, place(0, 0, 0, 2, 2));
            try scene.renderer.drawMesh(&scene.assets, .{ .mesh = plain, .cast_shadows = cast_shadows }, place(-0.5, 0, -1, 0.4, 0.4));
            try scene.renderer.drawLight(light, placement);
        },
    }
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    return std.testing.allocator.dupe(u8, pixels);
}

fn pixelAt(pixels: []const u8, x: usize) [4]u8 {
    return pixels[(32 * size.width + x) * 4 ..][0..4].*;
}

test "a sun's shadow: ambient alone in it, lit beside it, between on its edge, and the occluder lit" {
    const pixels = try renderShadowScene(true, 10);
    defer std.testing.allocator.free(pixels);
    // Pixel x is at (x + 0.5) / 32 − 1: 32 at 0.016, lit; 44 at 0.39, shadowed; 37 at 0.172, on the edge.
    try expectColor(lit_ground, pixelAt(pixels, 32));
    try expectColor(shadowed_ground, pixelAt(pixels, 44));
    const edge = pixelAt(pixels, 37)[0];
    if (!(edge > shadowed_ground[0] + 4 and edge < lit_ground[0] - 4)) {
        std.debug.print("the shadow's edge is {d}, not between {d} and {d}\n", .{ edge, shadowed_ground[0], lit_ground[0] });
        return error.TestUnexpectedPixel;
    }
    // The occluder, at x = −0.48, faces the sun with nothing between: lit, not shadowing itself.
    try expectColor(lit_ground, pixelAt(pixels, 16));
}

test "a sun and meshes drawn for the frame shadow as kept ones do, a non-caster casting none" {
    const kept = try renderShadowScene(true, 10);
    defer std.testing.allocator.free(kept);
    const drawn = try renderShadowSceneDrawn(true, 10, .for_the_frame);
    defer std.testing.allocator.free(drawn);
    try expectColor(shadowed_ground, pixelAt(drawn, 44));
    try std.testing.expectEqualSlices(u8, kept, drawn);
    const uncast = try renderShadowSceneDrawn(false, 10, .for_the_frame);
    defer std.testing.allocator.free(uncast);
    try expectColor(lit_ground, pixelAt(uncast, 44));
}

test "a mesh that casts no shadow leaves the ground lit" {
    const pixels = try renderShadowScene(false, 10);
    defer std.testing.allocator.free(pixels);
    try expectColor(lit_ground, pixelAt(pixels, 44));
}

test "past the shadow distance everything is lit" {
    // The ground is 5 from the camera and more: past a distance of 4.5, though the occluder is within it.
    const pixels = try renderShadowScene(true, 4.5);
    defer std.testing.allocator.free(pixels);
    try expectColor(lit_ground, pixelAt(pixels, 44));
}

fn renderGlow(bloom: ?engine.render_parts.Bloom) ![]const u8 {
    var stage: Stage = try .init();
    defer stage.deinit();
    // Black but for an emissive 4, past bloom's threshold of 1.
    const glow = try stage.addMesh("glow", .{ .material = .{ .base_color = .{ 0, 0, 0, 1 }, .emissive = .{ 4, 4, 4 } }, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const group = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0, .g = 0, .b = 0, .a = 1 }, .bloom = bloom });
    // A quarter-unit quad, 8 pixels, at the center: pixels 28 to 35.
    _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = glow }, place(0, 0, 0, 0.25, 0.25));
    const pixels = try scene.renderAndRead(group, front_camera, .r8g8b8a8_srgb);
    return std.testing.allocator.dupe(u8, pixels);
}

test "bloom spreads a bright quad's light into the clear beside it, less with distance, and nothing without it" {
    // Its exact shape is the shared filter's (`render_parts/BloomPass`), checked by the 2D renderer's
    // golden test; here, that the 3D renderer adds it: a pixel 3 beyond the quad's edge lifted well
    // above the clear, the far corner lifted less than half as much — at 64 pixels the chain's deepest
    // level is the whole image, so the corner is lifted too — and with no bloom the clear exactly.
    const bloomed = try renderGlow(.{ .threshold = 1, .intensity = 0.5 });
    defer std.testing.allocator.free(bloomed);
    const plain = try renderGlow(null);
    defer std.testing.allocator.free(plain);
    const near = pixelAt(bloomed, 38)[0];
    const corner = bloomed[(2 * size.width + 2) * 4];
    try expectColor(clear, pixelAt(plain, 38));
    if (!(near > clear[0] + 20 and corner > clear[0] and (corner - clear[0]) * 2 < near - clear[0])) {
        std.debug.print("beside the glow {d}, the corner {d}, the clear {d}\n", .{ near, corner, clear[0] });
        return error.TestUnexpectedPixel;
    }
}

// What a frame cost is read for the passes it ran and none other — a pass timed into another's slot, or
// a time left from a pass not run, shows here — and its counts are what it drew: four quads, one past
// the view's edge, two kinds of material from two meshes, the same four casting.
test "a measured frame times each pass it ran, none it did not, and counts what it drew" {
    var stage: Stage = try .init();
    defer stage.deinit();
    stage.options.measure = true;
    stage.options.shadow_map_size = 128;
    const plain = try stage.addMesh("plain", .{ .material = white_rough, .textures = &.{} });
    const masked = try stage.addMesh("masked", .{ .material = .{ .alpha = .mask }, .textures = &.{} });
    var scene = try stage.open();
    defer scene.deinit();
    const timed = scene.backend.gpuContext().limits().pass_times;

    const bare = try scene.renderer.createGroup();
    _ = try scene.renderer.addMesh(bare, &scene.assets, .{ .mesh = plain }, place(0, 0, 0, 1, 1));
    _ = try scene.renderAndRead(bare, front_camera, .r8g8b8a8_srgb);
    var stats = try scene.renderer.readStats();
    try std.testing.expectEqual(timed, stats.gpu_frame != null);
    for (std.enums.values(Renderer3D.Pass)) |pass| {
        const ran = pass == .forward or pass == .post;
        try std.testing.expectEqual(timed and ran, stats.gpu_times.get(pass) != null);
    }

    const full = try scene.renderer.createGroup();
    scene.renderer.setEnvironment(full, .{ .ambient = .{ .r = 0.2, .g = 0.2, .b = 0.2, .a = 1 }, .bloom = .{ .threshold = 1, .intensity = 0.5 } });
    _ = try scene.renderer.addMesh(full, &scene.assets, .{ .mesh = plain }, place(-0.5, 0, 0, 0.5, 0.5));
    _ = try scene.renderer.addMesh(full, &scene.assets, .{ .mesh = plain }, place(0.5, 0, 0, 0.5, 0.5));
    _ = try scene.renderer.addMesh(full, &scene.assets, .{ .mesh = masked }, place(0, 0.5, 0, 0.5, 0.5));
    // Past the view's right edge, x = 1, and past the shadow's sphere round the view out to 10 — centered
    // on the origin, √(1 + 1 + 5²) = 5.2 across — by more than its half width.
    _ = try scene.renderer.addMesh(full, &scene.assets, .{ .mesh = masked }, place(8, 0, 0, 0.5, 0.5));
    var light, const placement = sun(math.Vector.normalize(math.Vec3f{ .x = 0, .y = 0, .z = 1 }));
    light.kind = .{ .directional = .{ .shadow = .{ .distance = 10 } } };
    _ = try scene.renderer.addLight(full, light, placement);
    _ = try scene.renderer.addLight(full, .{ .color = .{ .r = 1, .g = 1, .b = 1, .a = 1 }, .intensity = 1, .kind = .{ .point = .{ .range = 2 } } }, place(0, 0, -1, 1, 1));
    try scene.renderer.drawLines(&.{.{ .from = .{ .x = -0.5, .y = 0, .z = 0 }, .to = .{ .x = 0.5, .y = 0, .z = 0 }, .color = .{ .r = 1, .g = 1, .b = 1, .a = 1 } }}, 2);
    _ = try scene.renderAndRead(full, front_camera, .r8g8b8a8_srgb);
    stats = try scene.renderer.readStats();
    // Every pass but the clusters' culls, with no clustered mesh to cull.
    for (std.enums.values(Renderer3D.Pass)) |pass| {
        const ran = pass != .forward_cull and pass != .shadow_cull;
        try std.testing.expectEqual(timed and ran, stats.gpu_times.get(pass) != null);
    }

    const draws: Renderer3D.Counts.Draws = .{ .drawn = 3, .culled = 1, .triangles = 6, .pipelines_bound = 2, .meshes_bound = 2 };
    try std.testing.expectEqual(draws, stats.counts.forward);
    try std.testing.expectEqual(1, stats.counts.point_lights);
    // Its reach, 2 round a point 1 in front of the quads, lands in some clusters, not all.
    try std.testing.expect(stats.counts.cluster_lights > 0 and stats.counts.cluster_lights < 16 * 9 * 24);
    // The sun looks along +z, as the camera does: the shadow's view holds what the camera's does.
    try std.testing.expectEqual(draws, stats.counts.shadow);
}

fn expectColor(want: [4]u8, got: [4]u8) !void {
    if (!reference.withinTolerance(&got, &want)) {
        std.debug.print("the quad's center is {any}, expected {any}\n", .{ got, want });
        return error.TestUnexpectedPixel;
    }
}

// The clusters chosen on the GPU and a submesh's levels are two ways to draw one surface. At a bound of
// no pixels the clusters drawn are its leaves — the full surface — so a cull that draws nothing, draws a
// cluster twice or places one wrongly, in the scene or in the shadow, shows against the levels' picture.
test "a clustered sphere drawn at a bound of no pixels is its full surface and shadow, as its levels draw them" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const sphere = try stage.addFixtureSphere();
    const ground = try stage.addMesh("ground", .{ .material = white_rough, .textures = &.{} });
    stage.options.detail_pixels = 0;
    stage.options.measure = true;
    stage.options.shadow_map_size = 256;

    var pictures: [2][]u8 = undefined;
    var drawn: usize = 0;
    defer for (pictures[0..drawn]) |picture| std.testing.allocator.free(picture);
    for ([_]bool{ false, true }) |clusters| {
        stage.options.clusters = clusters;
        var scene = try stage.open();
        defer scene.deinit();
        const gpu = scene.backend.gpuContext();
        if (!drawsClusters(gpu)) return error.SkipZigTest;
        const group = try scene.renderer.createGroup();
        scene.renderer.setEnvironment(group, .{ .ambient = .{ .r = 0.2, .g = 0.2, .b = 0.2, .a = 1 } });
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = sphere }, place(0, 0, 3, 1, 1));
        // A wall behind it, catching its shadow.
        _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = ground }, place(0, 0, 5, 6, 6));
        var light, const placement = sun(math.Vector.normalize(math.Vec3f{ .x = 0.4, .y = -0.3, .z = 1 }));
        light.kind = .{ .directional = .{ .shadow = .{ .distance = 10 } } };
        _ = try scene.renderer.addLight(group, light, placement);
        pictures[drawn] = try std.testing.allocator.dupe(u8, try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb));
        drawn += 1;
        if (!clusters) continue;
        // Drawn by its clusters in both passes, each cull timed.
        const stats = try scene.renderer.readStats();
        try std.testing.expectEqual(@as(u32, 1), stats.counts.forward.clustered);
        try std.testing.expectEqual(@as(u32, 1), stats.counts.shadow.clustered);
        if (gpu.limits().pass_times) {
            try std.testing.expect(stats.gpu_times.get(.forward_cull) != null);
            try std.testing.expect(stats.gpu_times.get(.shadow_cull) != null);
        }
    }
    var differing: usize = 0;
    var at: usize = 0;
    while (at < pictures[0].len) : (at += 4) {
        if (!reference.withinTolerance(pictures[1][at..][0..4], pictures[0][at..][0..4])) differing += 1;
    }
    if (differing > 0) {
        std.debug.print("{d} pixels differ between the sphere drawn by its clusters and by its levels\n", .{differing});
        return error.TestUnexpectedPixel;
    }
}

// The fixtures' sphere's full surface as its baked file holds it: the clusters of no deviation, and
// their triangles — read here, apart from the renderer, from the buffer beside its layout.
/// Whether `gpu` draws a submesh by its clusters, which needs compute and mesh shaders.
fn drawsClusters(gpu: Gpu.Context) bool {
    return gpu.limits().compute and gpu.limits().mesh_shaders;
}

fn readSphereLeaves(arena: std.mem.Allocator) !Renderer3D.Clustered.Cut {
    const io = std.testing.io;
    const fixtures = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
    const entry = fixtures.entries.get(.{ .mesh = .fromInt(0xff833280_9c8f_4740_871e_6924359e0480) }).?;
    const layout_path = if (std.fs.path.isAbsolute(entry.artifact_path)) entry.artifact_path else try std.fs.path.join(arena, &.{ std.fs.path.dirname(pipeline_fixtures.manifest).?, entry.artifact_path });
    const layout = try MeshLayout.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, layout_path, arena, .limited(1 << 20)));
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(arena, &.{ std.fs.path.dirname(layout_path).?, layout.buffer }), arena, .limited(1 << 26));
    const at = @as(usize, layout.vertex_count) * @sizeOf(MeshLayout.Vertex) + @as(usize, layout.index_count) * @sizeOf(u32);
    var leaves: Renderer3D.Clustered.Cut = .{};
    for (0..layout.cluster_count) |index| {
        const cluster = std.mem.bytesToValue(MeshLayout.Cluster, bytes[at + index * @sizeOf(MeshLayout.Cluster) ..][0..@sizeOf(MeshLayout.Cluster)]);
        if (cluster.deviation != 0) continue;
        leaves.clusters += 1;
        leaves.triangles += cluster.triangle_count;
    }
    return leaves;
}

// What the GPU chose is counted where it chose it: a count of what the cull did not keep, of another
// frame's, or of the forward pass's in the shadow's, misses one of these. At a bound of no pixels the
// sphere in full view is its leaves in both passes — 8192 triangles, the whole sphere — far away at a
// pixel's bound fewer, and hidden none, the frame drawing nothing clustered counted all the same.
test "what the GPU chose to draw by clusters is read back: the full surface, a coarser cut, and none" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const sphere = try stage.addFixtureSphere();
    const leaves = try readSphereLeaves(stage.arena.allocator());
    try std.testing.expectEqual(@as(u32, 8192), leaves.triangles);
    for ([_]f32{ 0, 1 }) |bound| {
        stage.options.detail_pixels = bound;
        var scene = try stage.open();
        defer scene.deinit();
        if (!drawsClusters(scene.backend.gpuContext()) or !scene.backend.gpuContext().limits().counters) return error.SkipZigTest;
        const group = try scene.renderer.createGroup();
        const drawn = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = sphere }, place(0, 0, 3, 1, 1));
        var light, const placement = sun(math.Vector.normalize(math.Vec3f{ .x = 0.4, .y = -0.3, .z = 1 }));
        light.kind = .{ .directional = .{ .shadow = .{ .distance = 10 } } };
        _ = try scene.renderer.addLight(group, light, placement);
        // Read back, so the frame has finished.
        _ = try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb);
        const near = (try scene.renderer.readStats()).clustered.?;
        if (bound == 0) {
            try std.testing.expectEqual(leaves, near.forward);
            try std.testing.expectEqual(near.forward, near.shadow);
            continue;
        }
        scene.renderer.setTransform(.{ .mesh = drawn }, place(0, 0, 40, 1, 1));
        _ = try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb);
        const far = (try scene.renderer.readStats()).clustered.?;
        try std.testing.expect(far.frame > near.frame);
        try std.testing.expect(far.forward.triangles > 0 and far.forward.triangles < leaves.triangles);
        try std.testing.expect(far.forward.clusters > 0 and far.forward.clusters < leaves.clusters);
        scene.renderer.setVisible(.{ .mesh = drawn }, false);
        _ = try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb);
        const hidden = (try scene.renderer.readStats()).clustered.?;
        try std.testing.expect(hidden.frame > far.frame);
        try std.testing.expectEqual(Renderer3D.Clustered{ .frame = hidden.frame, .forward = .{}, .shadow = .{} }, hidden);
    }
}

// A crack between clusters drawn at different depths of the hierarchy shows the clear through the
// surface. White on black, the sphere is drawn at bounds mixing depths, near and far and turned, and
// every pixel inside its full surface's outline — by as far as the bound lets a silhouette stray — must
// be the sphere's; and at a coarse bound its outline is not the full surface's, which a cull drawing
// every cluster at once would leave it.
test "a clustered sphere is drawn coarser far from the camera, with no crack wherever the cut falls" {
    var stage: Stage = try .init();
    defer stage.deinit();
    const sphere = try stage.addFixtureSphere();
    var outlines: std.ArrayList([]u8) = .empty;
    defer {
        for (outlines.items) |outline| std.testing.allocator.free(outline);
        outlines.deinit(std.testing.allocator);
    }
    const Case = struct { distance: f32, turn: f32 };
    const cases = [_]Case{ .{ .distance = 2.5, .turn = 0 }, .{ .distance = 3, .turn = 0.7 }, .{ .distance = 5, .turn = 1.9 }, .{ .distance = 9, .turn = 2.6 } };
    const white: math.Color = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
    const black: math.Color = .{ .r = 0, .g = 0, .b = 0, .a = 1 };

    // The full surface by its levels, at no pixels' bound: each case's outline.
    stage.options.clusters = false;
    stage.options.detail_pixels = 0;
    {
        var scene = try stage.open();
        defer scene.deinit();
        if (!drawsClusters(scene.backend.gpuContext())) return error.SkipZigTest;
        for (cases) |case| {
            const group = try scene.renderer.createGroup();
            scene.renderer.setEnvironment(group, .{ .ambient = white });
            scene.renderer.setClearColor(group, black);
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = sphere }, placeSphere(case.distance, case.turn));
            try outlines.append(std.testing.allocator, try std.testing.allocator.dupe(u8, try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb)));
        }
    }
    stage.options.clusters = true;
    for ([_]f32{ 1, 3, 12 }) |bound| {
        stage.options.detail_pixels = bound;
        var scene = try stage.open();
        defer scene.deinit();
        var differing: usize = 0;
        for (cases, outlines.items) |case, outline| {
            const group = try scene.renderer.createGroup();
            scene.renderer.setEnvironment(group, .{ .ambient = white });
            scene.renderer.setClearColor(group, black);
            _ = try scene.renderer.addMesh(group, &scene.assets, .{ .mesh = sphere }, placeSphere(case.distance, case.turn));
            const pixels = try scene.renderAndRead(group, sphere_camera, .r8g8b8a8_srgb);
            for (0..size.height) |y| for (0..size.width) |x| {
                const at = (y * size.width + x) * 4;
                if (pixels[at] != outline[at]) differing += 1;
                if (isWellInside(outline, x, y, @intFromFloat(@ceil(bound))) and pixels[at] < 250) {
                    std.debug.print("a crack at ({d}, {d}): {d} at a bound of {d} pixels, the sphere {d} away\n", .{ x, y, pixels[at], bound, case.distance });
                    return error.TestUnexpectedPixel;
                }
            };
        }
        // At a bound of a few pixels the outline moves; within one pixel it may not.
        if (bound >= 12 and differing == 0) return error.TestExpectedCoarserOutline;
    }
}

/// Whether every pixel within `margin` of `(x, y)` each way is white in `outline`: inside a silhouette by
/// as far as a coarser one, straying up to `margin` pixels from it, may cut in.
fn isWellInside(outline: []const u8, x: usize, y: usize, margin: usize) bool {
    if (x < margin or y < margin or x + margin >= size.width or y + margin >= size.height) return false;
    for (y - margin..y + margin + 1) |near_y| for (x - margin..x + margin + 1) |near_x| {
        if (outline[(near_y * size.width + near_x) * 4] < 250) return false;
    };
    return true;
}

/// A perspective camera at the origin looking along +z, 60° from the bottom of the view to its top.
const sphere_camera: engine.camera.Camera = .{ .perspective = .init(.{ .projection = .{ .fov_y = std.math.pi / 3.0, .near = 0.1, .far = 50 } }) };

/// The unit sphere `distance` ahead, turned by `turn` about y then x.
fn placeSphere(distance: f32, turn: f32) math.Mat4f {
    const rotation = math.Quat.mul(math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, turn), math.Quat.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, turn * 0.6));
    return (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = distance }, .rotation = rotation }).mat4();
}

/// A placement at `(x, y, z)`, scaled by `sx` and `sy`.
fn place(x: f32, y: f32, z: f32, sx: f32, sy: f32) math.Mat4f {
    return (math.Transform3D{ .position = .{ .x = x, .y = y, .z = z }, .scale = .{ .x = sx, .y = sy, .z = 1 } }).mat4();
}

/// A half-unit quad at `x`, turned by `rotation`.
fn placeTurned(x: f32, rotation: math.Quat) math.Mat4f {
    return (math.Transform3D{ .position = .{ .x = x, .y = 0, .z = 0 }, .rotation = rotation, .scale = .{ .x = 0.5, .y = 0.5, .z = 1 } }).mat4();
}

const Probe = struct { x: usize, y: usize, rgba: [4]u8 };

fn expectPixels(pixels: []const u8, probes: []const Probe) !void {
    var failed = false;
    for (probes) |probe| {
        const at = (probe.y * size.width + probe.x) * 4;
        const got = pixels[at..][0..4];
        if (!reference.withinTolerance(got, &probe.rgba)) {
            std.debug.print("pixel ({d}, {d}) is {any}, expected {any}\n", .{ probe.x, probe.y, got.*, probe.rgba });
            failed = true;
        }
    }
    if (failed) return error.TestUnexpectedPixel;
}

/// A mesh made in code: the quad, its material, and the 2x2 textures its material names.
const Model = struct {
    material: MeshLayout.Material = .{},
    textures: []const Texture = &.{.{}},
    /// Every vertex's normal: square out of the quad's front, unless a test says otherwise.
    normal: [3]f32 = .{ 0, 0, -1 },
    /// The mesh axis the quad is square to: z, its front toward −z, unless a test lays it square to x or
    /// y, its positions, normals and tangents turned onto that axis.
    square_to: Axis = .z,
    /// A simpler level of detail beside the quad, over its four corners, when given.
    simpler: ?Simpler = null,

    const Simpler = struct {
        indices: []const u32,
        deviation: f32,
    };

    const Axis = enum {
        z,
        x,
        y,

        /// A direction in the mesh's space of the quad square to z, turned onto this axis: square to x by
        /// a quarter about y, (x, y, z) to (−z, y, x); square to y by a quarter about x, to (x, −z, y).
        fn turn(axis: Axis, direction: [3]f32) [3]f32 {
            const x, const y, const z = direction;
            return switch (axis) {
                .z => direction,
                .x => .{ -z, y, x },
                .y => .{ x, -z, y },
            };
        }

        /// The placement turning a quad laid square to this axis back to face the camera, as the quad
        /// square to z does unplaced.
        fn facingFront(axis: Axis) math.Mat4f {
            const rotation: math.Quat = switch (axis) {
                .z => .identity,
                .x => math.Quat.fromAxisAngle(.{ .x = 0, .y = 1, .z = 0 }, std.math.pi / 2.0),
                .y => math.Quat.fromAxisAngle(.{ .x = 1, .y = 0, .z = 0 }, -std.math.pi / 2.0),
            };
            return (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = rotation }).mat4();
        }
    };

    const Texture = struct {
        /// Red, green over blue, white, unless a test says otherwise.
        texels: [4][4]u8 = .{ .{ 255, 0, 0, 255 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 255, 255 } },
        /// A square page of `side` texels in place of `texels`, rows top first.
        page: ?struct { side: u32, texels: []const [4]u8 } = null,
        color_space: asset.texture.ColorSpace = .srgb,
        filter: asset.texture.Filter = .nearest,

        /// Its page as written: its side and its bytes.
        fn written(self: *const Texture) struct { math.Size2Du, []const u8 } {
            if (self.page) |page| return .{ .{ .width = page.side, .height = page.side }, std.mem.sliceAsBytes(page.texels) };
            return .{ .{ .width = 2, .height = 2 }, std.mem.sliceAsBytes(&self.texels) };
        }
    };
};

/// An artifact root of the test's own, written as meshes are added, and its manifest.
const Stage = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    manifest: asset.Manifest = .{},
    count: u8 = 0,
    options: Renderer3D.Options = .{},

    fn init() !Stage {
        return .{ .tmp = std.testing.tmpDir(.{}), .arena = .init(std.testing.allocator) };
    }

    fn deinit(self: *Stage) void {
        self.arena.deinit();
        self.tmp.cleanup();
    }

    fn root(self: *Stage) ![]const u8 {
        return std.fs.path.join(self.arena.allocator(), &.{ ".zig-cache", "tmp", &self.tmp.sub_path });
    }

    /// `model` written as `<name>.json`, its buffer and its page, under a handle of its own.
    fn addMesh(self: *Stage, name: []const u8, model: Model) !asset.MeshHandle {
        const arena = self.arena.allocator();
        const io = std.testing.io;
        const Vertex = MeshLayout.Vertex;
        // Bottom-left, bottom-right, top-right, top-left: counterclockwise seen from in front, at -z. +u is
        // +x and green, up the image, +y: cross((0, 0, -1), (1, 0, 0)) = (0, -1, 0), so w is -1.
        const axis = model.square_to;
        const tangent_xyz = axis.turn(.{ 1, 0, 0 });
        const tangent = [4]f32{ tangent_xyz[0], tangent_xyz[1], tangent_xyz[2], -1 };
        const normal = axis.turn(model.normal);
        const vertices = [_]Vertex{
            .{ .position = axis.turn(.{ -0.5, -0.5, 0 }), .u = 0, .normal = normal, .v = 1, .tangent = tangent },
            .{ .position = axis.turn(.{ 0.5, -0.5, 0 }), .u = 1, .normal = normal, .v = 1, .tangent = tangent },
            .{ .position = axis.turn(.{ 0.5, 0.5, 0 }), .u = 1, .normal = normal, .v = 0, .tangent = tangent },
            .{ .position = axis.turn(.{ -0.5, 0.5, 0 }), .u = 0, .normal = normal, .v = 0, .tangent = tangent },
        };
        const quad = [_]u32{ 0, 1, 2, 2, 3, 0 };
        const indices = try std.mem.concat(arena, u32, &.{ &quad, if (model.simpler) |simpler| simpler.indices else &.{} });
        const levels: []const MeshLayout.Level = if (model.simpler) |simpler|
            try arena.dupe(MeshLayout.Level, &.{ .{ .first_index = 0, .index_count = quad.len }, .{ .first_index = quad.len, .index_count = @intCast(simpler.indices.len), .deviation = simpler.deviation } })
        else
            &.{.{ .first_index = 0, .index_count = quad.len }};
        const buffer = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(&vertices), std.mem.sliceAsBytes(indices) });
        var bounds: MeshLayout.Bounds = .{ .min = vertices[0].position, .max = vertices[0].position };
        for (vertices[1..]) |vertex| for (0..3) |at| {
            bounds.min[at] = @min(bounds.min[at], vertex.position[at]);
            bounds.max[at] = @max(bounds.max[at], vertex.position[at]);
        };
        const textures = try arena.alloc(MeshLayout.Texture, model.textures.len);
        for (textures, model.textures, 0..) |*texture, made, index| {
            texture.* = .{ .page = try std.fmt.allocPrint(arena, "{s}_{d}.texture", .{ name, index }), .filter = made.filter, .wrap_u = .clamp_to_edge, .wrap_v = .clamp_to_edge };
            try self.writeTexture(texture.page, made, 1);
        }
        const layout: MeshLayout = .{
            .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
            .vertex_count = vertices.len,
            .index_count = @intCast(indices.len),
            .bounds = bounds,
            .submeshes = try arena.dupe(MeshLayout.Submesh, &.{.{ .levels = levels, .material = 0, .bounds = bounds }}),
            .materials = &.{model.material},
            .textures = textures,
        };
        var written: std.Io.Writer.Allocating = .init(arena);
        try layout.write(&written.writer);
        try self.tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .data = written.written() });
        try self.tmp.dir.writeFile(io, .{ .sub_path = layout.buffer, .data = buffer });

        self.count += 1;
        const handle: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, self.count));
        try self.manifest.entries.put(arena, .{ .mesh = handle }, .{ .artifact_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .metadata = .{ .mesh = .{} } });
        return handle;
    }

    /// `made` written as `<name>.texture` with every mip level and registered as a texture asset, under
    /// a handle of its own.
    fn addTexture(self: *Stage, name: []const u8, made: Model.Texture) !asset.TextureHandle {
        const arena = self.arena.allocator();
        const page = try std.fmt.allocPrint(arena, "{s}.texture", .{name});
        const page_size, _ = made.written();
        try self.writeTexture(page, made, asset.TextureImage.countLevels(.{ .w = page_size.width, .h = page_size.height }));
        self.count += 1;
        const handle: asset.TextureHandle = .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, self.count));
        try self.manifest.entries.put(arena, .{ .texture = handle }, .{ .artifact_path = page, .metadata = .{ .texture = .{ .color_space = made.color_space, .filter = made.filter, .compression = .none } } });
        return handle;
    }

    /// `made` baked as `name`, `levels` deep, in its color space: each level below the first the
    /// average of four texels of the one above, to the nearest byte (`averageLevel`), as the baker makes
    /// an opaque texture's levels — what a test's linear textures are.
    fn writeTexture(self: *Stage, name: []const u8, made: Model.Texture, levels: u32) !void {
        const arena = self.arena.allocator();
        const page_size, const bytes = made.written();
        const level_0: asset.TextureImage.Size = .{ .w = page_size.width, .h = page_size.height };
        const format: asset.TextureImage.Format = switch (made.color_space) {
            .srgb => .rgba8_srgb,
            .linear => .rgba8_unorm,
        };
        const chain = try arena.alloc(u8, asset.TextureImage.countBytes(format, level_0, levels));
        @memcpy(chain[0..bytes.len], bytes);
        const image: asset.TextureImage = .{ .format = format, .size = level_0, .levels = levels, .texels = chain };
        for (1..levels) |index| {
            const above = image.level(@intCast(index - 1));
            const above_size = asset.TextureImage.computeLevelSize(level_0, @intCast(index - 1));
            const below_size = asset.TextureImage.computeLevelSize(level_0, @intCast(index));
            const below: []u8 = @constCast(image.level(@intCast(index)));
            for (0..below_size.h) |y| for (0..below_size.w) |x| for (0..4) |c| {
                var sum: f32 = 0;
                for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                    sum += @floatFromInt(above[((y * 2 + dy) * above_size.w + x * 2 + dx) * 4 + c]);
                };
                below[(y * below_size.w + x) * 4 + c] = @intFromFloat(@round(sum / 4));
            };
        }
        var written: std.Io.Writer.Allocating = .init(arena);
        try image.write(&written.writer);
        try self.tmp.dir.writeFile(std.testing.io, .{ .sub_path = name, .data = written.written() });
    }

    /// The fixtures' sphere (`tests/assets/meshes/sphere.glb`) as the real pipeline baked it: a unit sphere
    /// of 8192 triangles, the smallest a submesh is cut into clusters at.
    fn addFixtureSphere(self: *Stage) !asset.MeshHandle {
        const arena = self.arena.allocator();
        const fixtures = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(std.testing.io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
        const handle: asset.MeshHandle = .fromInt(0xff833280_9c8f_4740_871e_6924359e0480);
        try self.manifest.entries.put(arena, .{ .mesh = handle }, fixtures.entries.get(.{ .mesh = handle }).?);
        return handle;
    }

    /// A renderer and an asset manager over the meshes added, on the shared headless device.
    fn open(self: *Stage) !Scene {
        const stage = self;
        const arena = self.arena.allocator();
        var written: std.Io.Writer.Allocating = .init(arena);
        try self.manifest.write(&written.writer);
        try self.tmp.dir.writeFile(std.testing.io, .{ .sub_path = asset.manifest_file_name, .data = written.written() });
        const backend = try gpu_backend.testing.device(gpu_config);
        const gpu = backend.gpuContext();
        const manager = try std.testing.allocator.create(GpuManager);
        errdefer std.testing.allocator.destroy(manager);
        manager.* = try .init(std.testing.allocator, std.testing.io, gpu, null, try self.root());
        errdefer manager.deinit();
        var renderer: Renderer3D = try .init(std.testing.allocator, gpu, stage.options);
        errdefer renderer.deinit();
        return .{ .backend = backend, .manager = manager, .assets = .init(std.testing.allocator, manager.assets()), .renderer = renderer };
    }
};

/// What a test draws with: the device, its asset manager, the meshes it holds, and the renderer.
const Scene = struct {
    backend: *Backend,
    manager: *GpuManager,
    assets: engine.AssetSet,
    renderer: Renderer3D,
    /// The last frame read back.
    pixels: std.ArrayList(u8) = .empty,

    fn deinit(self: *Scene) void {
        self.pixels.deinit(std.testing.allocator);
        self.renderer.deinit();
        self.assets.deinit();
        self.manager.deinit();
        std.testing.allocator.destroy(self.manager);
    }

    /// `group` drawn through `camera` onto a fresh output of `format`, read back — valid until the next.
    fn renderAndRead(self: *Scene, group: Renderer3D.Group, camera: engine.camera.Camera, format: Gpu.Format.Color) ![]const u8 {
        const gpu = self.backend.gpuContext();
        const desc: Gpu.OffscreenTarget.Desc = .{ .size = size, .format = .{ .color = format }, .readable = true };
        const output = try gpu.createOffscreenTarget(desc);
        defer gpu.destroyOffscreenTarget(output);
        const readback = try gpu.createReadbackBuffer(Gpu.OffscreenTarget.computeReadbackSize(desc.size, desc.format).?);
        defer gpu.destroyBuffer(readback);

        const frame = try self.backend.beginRendering();
        errdefer gpu_backend.testing.abandonFrame(self.backend);
        try self.renderer.render(frame, group, camera, .{ .offscreen = output });
        try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try self.backend.endRendering();
        try self.backend.submit();
        self.pixels.clearRetainingCapacity();
        try self.pixels.appendSlice(std.testing.allocator, try gpu.readbackBytes(readback));
        return self.pixels.items;
    }
};
