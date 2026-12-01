//! Golden-image tests of the 3D renderer: `zig build test-golden`.
//!
//! Meshes made in code — a layout, a buffer and pages written into an artifact root of the test's own,
//! loaded by the real asset manager on a headless device — drawn through `Renderer3D` onto a readable
//! output and read back. As the 2D golden test does, each scene is checked by probes whose values are
//! derived by hand beside them, and the first by a reference image too (`references/scene3d.png`;
//! `EGG9_UPDATE_GOLDEN=1` rewrites it).
//!
//! The quad every scene draws is a unit square facing -z, towards a camera behind it looking along +z,
//! its texture upright: u along +x, v down the image. Its texture is 2x2, sampled nearest — red, green
//! over blue, white — so each quadrant of the quad is one colour, and which lands where says the
//! orientation.

const std = @import("std");
const engine = @import("egg-9");
const vulkan = @import("vulkan_api");
const asset = @import("asset");
const asset_manager = @import("asset_manager");
const reference = @import("reference.zig");

const math = engine.math;
const Gpu = engine.Gpu;
const Renderer3D = engine.renderer3d.Renderer3D;
const MeshLayout = asset.MeshLayout;
const GpuManager = asset_manager.Manager(.{ .gpu = .{} });
const gpu_config = vulkan.testing.headless(1);
const Backend = vulkan.Backend(gpu_config);

const size = math.Size2Du{ .width = 64, .height = 64 };
const reference_path = "tests/rendering/references/scene3d.png";
const actual_path = "tests/rendering/references/scene3d.actual.png";

/// The clear every scene shows around what it draws: 0.1 linear, sRGB 0.349, 89.
const clear: [4]u8 = .{ 89, 89, 89, 255 };
/// Each colour at half its light, 0.5 linear: sRGB 1.055 · 0.5^(1/2.4) − 0.055 = 0.7354, 188.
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
    try reference.expect(std.testing.allocator, size, pixels, reference_path, actual_path);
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
    // Three half-unit quads, 16 pixels each, centred at x = -0.6, 0 and 0.6 (pixels 4..19, 24..39 and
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
        .texels = .{ .{ 255, 0, 0, 0 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 255, 255 } },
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

test "through a perspective camera the nearer of two quads covers the farther, whichever was added first" {
    for ([_]bool{ false, true }) |near_first| {
        var stage: Stage = try .init();
        defer stage.deinit();
        const red = try stage.addMesh("red", .{ .material = .{ .base_color = .{ 1, 0, 0, 1 } } });
        const blue = try stage.addMesh("blue", .{ .material = .{ .base_color = .{ 0, 0, 1, 1 } } });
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

/// A mesh made in code: the quad, its material, and its 2x2 texture's texels.
const Model = struct {
    material: MeshLayout.Material = .{},
    texels: [4][4]u8 = .{ .{ 255, 0, 0, 255 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 255, 255 } },
};

/// An artifact root of the test's own, written as meshes are added, and its manifest.
const Stage = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    manifest: asset.Manifest = .{},
    count: u8 = 0,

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
        // Bottom-left, bottom-right, top-right, top-left: anticlockwise seen from in front, at -z. +u is
        // +x and green, up the image, +y: cross((0, 0, -1), (1, 0, 0)) = (0, -1, 0), so w is -1.
        const tangent = [4]f32{ 1, 0, 0, -1 };
        const vertices = [_]Vertex{
            .{ .position = .{ -0.5, -0.5, 0 }, .u = 0, .normal = .{ 0, 0, -1 }, .v = 1, .tangent = tangent },
            .{ .position = .{ 0.5, -0.5, 0 }, .u = 1, .normal = .{ 0, 0, -1 }, .v = 1, .tangent = tangent },
            .{ .position = .{ 0.5, 0.5, 0 }, .u = 1, .normal = .{ 0, 0, -1 }, .v = 0, .tangent = tangent },
            .{ .position = .{ -0.5, 0.5, 0 }, .u = 0, .normal = .{ 0, 0, -1 }, .v = 0, .tangent = tangent },
        };
        const indices = [_]u32{ 0, 1, 2, 2, 3, 0 };
        const buffer = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(&vertices), std.mem.sliceAsBytes(&indices) });
        const bounds: MeshLayout.Bounds = .{ .min = .{ -0.5, -0.5, 0 }, .max = .{ 0.5, 0.5, 0 } };
        const textured = model.material.base_color_texture != null;
        const layout: MeshLayout = .{
            .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
            .vertex_count = vertices.len,
            .index_count = indices.len,
            .bounds = bounds,
            .submeshes = &.{.{ .first_index = 0, .index_count = indices.len, .material = 0, .bounds = bounds }},
            .materials = &.{model.material},
            .textures = if (textured) &.{.{ .page = try std.fmt.allocPrint(arena, "{s}.png", .{name}), .color_space = .srgb, .filter = .nearest, .wrap_u = .clamp_to_edge, .wrap_v = .clamp_to_edge, .mipmaps = false }} else &.{},
        };
        var written: std.Io.Writer.Allocating = .init(arena);
        try layout.write(&written.writer);
        try self.tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .data = written.written() });
        try self.tmp.dir.writeFile(io, .{ .sub_path = layout.buffer, .data = buffer });
        if (textured) {
            const page_path = try std.fs.path.join(arena, &.{ try self.root(), layout.textures[0].page });
            try reference.writePng(arena, .{ .width = 2, .height = 2 }, page_path, std.mem.sliceAsBytes(&model.texels));
        }

        self.count += 1;
        const handle: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, self.count));
        try self.manifest.entries.put(arena, .{ .mesh = handle }, .{ .artifact_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .metadata = .{ .mesh = .{} } });
        return handle;
    }

    /// A renderer and an asset manager over the meshes added, on the shared headless device.
    fn open(self: *Stage) !Scene {
        const arena = self.arena.allocator();
        var written: std.Io.Writer.Allocating = .init(arena);
        try self.manifest.write(&written.writer);
        try self.tmp.dir.writeFile(std.testing.io, .{ .sub_path = asset.manifest_file_name, .data = written.written() });
        const backend = try vulkan.testing.device(gpu_config);
        const gpu = backend.gpuContext();
        const manager = try std.testing.allocator.create(GpuManager);
        errdefer std.testing.allocator.destroy(manager);
        manager.* = try .init(std.testing.allocator, std.testing.io, gpu, try self.root());
        errdefer manager.deinit();
        var renderer: Renderer3D = try .init(std.testing.allocator, gpu);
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
        errdefer vulkan.testing.abandonFrame(self.backend);
        try self.renderer.render(frame, group, camera, .{ .offscreen = output });
        try (try frame.commandBuffer()).copyOffscreenTargetToBuffer(output, readback);
        try self.backend.endRendering();
        try self.backend.submit();
        self.pixels.clearRetainingCapacity();
        try self.pixels.appendSlice(std.testing.allocator, try gpu.readbackBytes(readback));
        return self.pixels.items;
    }
};
