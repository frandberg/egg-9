//! 3D renderer benchmark: `zig build bench-render --release=fast`, on Metal.
//!
//! Times `Renderer3D` drawing a heavy scene made in code onto a 1920×1080 output at four samples, on a
//! real headless device, through its own measure (`Renderer3D.Options.measure`):
//!
//! - **city** — a ground and 4 096 boxes of seeded heights on a 64×64 grid, one in eight of them a
//!   masked material, under a sun with its shadow and bloom, seen by a camera flying a fixed circle low
//!   over the roofs so that boxes stand behind boxes: what a pixel shaded more than once costs. Run
//!   with 0, 64, 256 and 1 024 point lights scattered at street level: what a light costs every pixel;
//! - **small** — 64 boxes and 4 point lights under the same sun: what a scene of a courtyard's size
//!   pays;
//! - **dense** — 256 spheres of 65 536 triangles each on a ground, under the same sun, drawn whole
//!   (`detail_pixels` 0) and at the coarsest level within a pixel (1): what levels of detail save. The
//!   sphere's levels are made here, not baked — every other ring and segment of the same vertices, each
//!   level's deviation the most a flat quad of it strays from the sphere;
//! - **spheres** — 2 025 of the pipeline fixtures' sphere, 8 192 triangles baked with its levels and its
//!   clusters, under the same sun, drawn whole, at its levels, and by its clusters, chosen on the GPU:
//!   what each way of drawing detail costs on one mesh.
//!
//! Each run draws 60 frames to warm up, then 300 measured, **one at a time**: a pass's time runs from its
//! start to its end, so a frame before it still running beside it on the GPU — as frames in flight do —
//! would be counted in it. For each pass it reports the median and the 95th percentile of the GPU's time,
//! the median of the CPU's time in `render`, and what the last frame drew, culled and bound — a clustered
//! submesh's triangles as the GPU counted them. Refuses to
//! run unoptimized, where the CPU's numbers would describe safety checks.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const gpu_backend = @import("gpu_backend");
const asset = @import("asset");
const asset_manager = @import("asset_manager");
const pipeline_fixtures = @import("fixtures");

const math = engine.math;
const Gpu = engine.Gpu;
const Renderer3D = engine.renderer3d.Renderer3D;
const Light = engine.renderer3d.light.Light;
const MeshLayout = asset.MeshLayout;
const Manager = asset_manager.Manager(.{ .gpu = .{} });

const config = @import("config").GpuConfig{ .rendering = true, .presentation = false, .max_frames_in_flight = 3 };
const Backend = gpu_backend.Backend(config);

const output_size = math.Size2Du{ .width = 1920, .height = 1080 };
const warm_up_frames = 60;
const measured_frames = 300;
const root = ".zig-cache/bench-render";

const Run = struct {
    scene: Scene,
    /// What stands along each side of the grid.
    side: u32,
    lights: u32 = 0,
    detail_pixels: f32 = 1,
    /// Draws a mesh baked with clusters by them (`Renderer3D.Options.clusters`).
    clusters: bool = false,

    const Scene = enum { city, small, dense, spheres };
};

const runs = [_]Run{
    .{ .scene = .city, .side = 64 },
    .{ .scene = .city, .side = 64, .lights = 64 },
    .{ .scene = .city, .side = 64, .lights = 256 },
    .{ .scene = .city, .side = 64, .lights = 1024 },
    .{ .scene = .small, .side = 8, .lights = 4 },
    .{ .scene = .dense, .side = 16, .detail_pixels = 0 },
    .{ .scene = .dense, .side = 16 },
    .{ .scene = .spheres, .side = 45, .detail_pixels = 0 },
    .{ .scene = .spheres, .side = 45 },
    .{ .scene = .spheres, .side = 45, .clusters = true },
};

/// The sphere's segments round it at its finest; half as many rings from pole to pole.
const sphere_segments = 256;
/// Its levels: each with half the segments and rings of the one before.
const sphere_levels = 5;

/// Grid cells apart, in world units.
const spacing: f32 = 3;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.gpa;
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    defer out.flush() catch {};

    if (builtin.mode != .fast) {
        try out.print("bench-render: build with --release=fast; a {t} build measures safety checks, not the code.\n", .{builtin.mode});
        try out.flush();
        std.process.exit(1);
    }

    const backend = try allocator.create(Backend);
    defer allocator.destroy(backend);
    backend.* = try Backend.init(allocator);
    defer backend.deinit();
    const gpu = backend.gpuContext();
    if (!gpu.limits().pass_times) {
        try out.writeAll("this device cannot time a pass (Gpu.Limits.pass_times): only the CPU's numbers are measured\n");
    }

    var cwd = std.Io.Dir.cwd();
    cwd.deleteTree(io, root) catch {};
    defer cwd.deleteTree(io, root) catch {};
    const meshes = try writeMeshes(allocator, io);

    try out.print("{d}x{d}, four samples, {d} frames measured after {d}; GPU times in ms, median / 95th percentile\n\n", .{ output_size.width, output_size.height, measured_frames, warm_up_frames });
    try out.writeAll("scene   lights  detail  clusters   shadow cull   shadow        forward cull  forward       bloom         post          total         CPU render  drawn  culled  casters  clustered  triangles  cluster triangles\n");
    for (runs) |run| {
        try out.flush();
        try measure(allocator, io, backend, meshes, run, out);
    }
}

const Meshes = struct { box: asset.MeshHandle, masked: asset.MeshHandle, sphere: asset.MeshHandle, baked_sphere: asset.MeshHandle };

/// The pipeline fixtures' sphere, as their manifest names its artifact.
const baked_sphere: asset.MeshHandle = .fromInt(0xff833280_9c8f_4740_871e_6924359e0480);

/// The unit box twice — a plain white material and a masked one — and the manifest naming both.
fn writeMeshes(allocator: std.mem.Allocator, io: std.Io) !Meshes {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var dir = try std.Io.Dir.cwd().createDirPathOpen(io, root, .{});
    defer dir.close(io);

    const Vertex = MeshLayout.Vertex;
    var vertices: [24]Vertex = undefined;
    var indices: [36]u32 = undefined;
    const normals = [_][3]f32{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } };
    for (normals, 0..) |n, face| {
        const normal: math.Vec3f = .{ .x = n[0], .y = n[1], .z = n[2] };
        // Up the face, and across it as cross(n, up): bottom-left, bottom-right, top-right, top-left is
        // then counterclockwise seen from outside, as a front face is (`asset.MeshLayout`).
        const up: math.Vec3f = if (n[1] != 0) .{ .x = 0, .y = 0, .z = 1 } else .{ .x = 0, .y = 1, .z = 0 };
        const across = math.Vector.cross3(normal, up);
        const corners = [_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
        for (corners, 0..) |corner, index| {
            const V = math.Vector;
            const at = V.add(V.add(V.mulScalar(normal, 0.5), V.mulScalar(across, corner[0] * 0.5)), V.mulScalar(up, corner[1] * 0.5));
            vertices[face * 4 + index] = .{
                .position = .{ at.x, at.y, at.z },
                .u = (corner[0] + 1) / 2,
                .normal = n,
                .v = (1 - corner[1]) / 2,
                .tangent = .{ across.x, across.y, across.z, 1 },
            };
        }
        const first: u32 = @intCast(face * 4);
        indices[face * 6 ..][0..6].* = .{ first, first + 1, first + 2, first + 2, first + 3, first };
    }
    const bounds: MeshLayout.Bounds = .{ .min = .{ -0.5, -0.5, -0.5 }, .max = .{ 0.5, 0.5, 0.5 } };
    const buffer = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(&vertices), std.mem.sliceAsBytes(&indices) });
    try dir.writeFile(io, .{ .sub_path = "box.bin", .data = buffer });

    var manifest: asset.Manifest = .{};
    const materials = [_]MeshLayout.Material{ .{ .metallic = 0, .roughness = 0.6 }, .{ .metallic = 0, .roughness = 0.8, .base_color = .{ 0.3, 0.7, 0.3, 1 }, .alpha = .mask } };
    var handles: [2]asset.MeshHandle = undefined;
    for (materials, &handles, [_][]const u8{ "box", "masked" }, 1..) |material, *handle, name, count| {
        const layout: MeshLayout = .{
            .buffer = "box.bin",
            .vertex_count = vertices.len,
            .index_count = indices.len,
            .bounds = bounds,
            .submeshes = &.{.{ .levels = &.{.{ .first_index = 0, .index_count = indices.len }}, .material = 0, .bounds = bounds }},
            .materials = &.{material},
            .textures = &.{},
        };
        var written: std.Io.Writer.Allocating = .init(arena);
        try layout.write(&written.writer);
        const path = try std.fmt.allocPrint(arena, "{s}.json", .{name});
        try dir.writeFile(io, .{ .sub_path = path, .data = written.written() });
        handle.* = .fromInt(0x00000000_0000_4000_8000_000000000000 | @as(u128, count));
        try manifest.entries.put(arena, .{ .mesh = handle.* }, .{ .artifact_path = path, .metadata = .{ .mesh = .{} } });
    }
    const sphere: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000000 | 3);
    try writeSphere(arena, io, dir);
    try manifest.entries.put(arena, .{ .mesh = sphere }, .{ .artifact_path = "sphere.json", .metadata = .{ .mesh = .{} } });
    const fixtures = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, pipeline_fixtures.manifest, arena, .limited(1 << 20)));
    try manifest.entries.put(arena, .{ .mesh = baked_sphere }, fixtures.entries.get(.{ .mesh = baked_sphere }).?);
    var written: std.Io.Writer.Allocating = .init(arena);
    try manifest.write(&written.writer);
    try dir.writeFile(io, .{ .sub_path = asset.manifest_file_name, .data = written.written() });
    return .{ .box = handles[0], .masked = handles[1], .sphere = sphere, .baked_sphere = baked_sphere };
}

/// A unit-radius sphere of `sphere_segments` segments and half as many rings, and its simpler levels over
/// the same vertices: every second, fourth, … ring and segment.
fn writeSphere(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) !void {
    const Vertex = MeshLayout.Vertex;
    const segments = sphere_segments;
    const rings = sphere_segments / 2;
    const vertices = try arena.alloc(Vertex, (segments + 1) * (rings + 1));
    for (0..rings + 1) |ring| for (0..segments + 1) |segment| {
        const theta = std.math.pi * @as(f32, @floatFromInt(ring)) / rings;
        const phi = 2 * std.math.pi * @as(f32, @floatFromInt(segment)) / segments;
        const normal = [3]f32{ @sin(theta) * @cos(phi), @cos(theta), @sin(theta) * @sin(phi) };
        vertices[ring * (segments + 1) + segment] = .{
            .position = normal,
            .u = @as(f32, @floatFromInt(segment)) / segments,
            .normal = normal,
            .v = @as(f32, @floatFromInt(ring)) / rings,
            .tangent = .{ -@sin(phi), 0, @cos(phi), 1 },
        };
    };
    var indices: std.ArrayList(u32) = .empty;
    var levels: [sphere_levels]MeshLayout.Level = undefined;
    for (&levels, 0..) |*level, index| {
        const step: usize = @as(usize, 1) << @intCast(index);
        const first = indices.items.len;
        var ring: usize = 0;
        while (ring < rings) : (ring += step) {
            var segment: usize = 0;
            while (segment < segments) : (segment += step) {
                const a: u32 = @intCast(ring * (segments + 1) + segment);
                const b: u32 = @intCast(ring * (segments + 1) + segment + step);
                const c: u32 = @intCast((ring + step) * (segments + 1) + segment + step);
                const d: u32 = @intCast((ring + step) * (segments + 1) + segment);
                for ([_][3]u32{ .{ a, b, c }, .{ c, d, a } }) |triangle| try appendFacing(arena, &indices, vertices, triangle);
            }
        }
        // A flat quad of the level spans 2π / n across and π / (n / 2) down, n its segments: its middle
        // is cos² of half of that nearer the center than the sphere.
        const half_span = std.math.pi / @as(f32, @floatFromInt(segments / step));
        level.* = .{
            .first_index = @intCast(first),
            .index_count = @intCast(indices.items.len - first),
            .deviation = if (index == 0) 0 else 1 - @cos(half_span) * @cos(half_span),
        };
    }
    const bounds: MeshLayout.Bounds = .{ .min = .{ -1, -1, -1 }, .max = .{ 1, 1, 1 } };
    const layout: MeshLayout = .{
        .buffer = "sphere.bin",
        .vertex_count = @intCast(vertices.len),
        .index_count = @intCast(indices.items.len),
        .bounds = bounds,
        .submeshes = &.{.{ .levels = &levels, .material = 0, .bounds = bounds }},
        .materials = &.{.{ .metallic = 0, .roughness = 0.4, .base_color = .{ 0.8, 0.5, 0.3, 1 } }},
        .textures = &.{},
    };
    var written: std.Io.Writer.Allocating = .init(arena);
    try layout.write(&written.writer);
    try dir.writeFile(io, .{ .sub_path = "sphere.json", .data = written.written() });
    try dir.writeFile(io, .{ .sub_path = "sphere.bin", .data = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(vertices), std.mem.sliceAsBytes(indices.items) }) });
}

/// `triangle` appended front out, as the format winds a front face (`asset.MeshLayout`): `cross(b − a,
/// c − a)` into the surface. One whose corners meet at a pole is dropped.
fn appendFacing(arena: std.mem.Allocator, indices: *std.ArrayList(u32), vertices: []const MeshLayout.Vertex, triangle: [3]u32) !void {
    const V = math.Vector;
    var corners: [3]math.Vec3f = undefined;
    for (&corners, triangle) |*corner, index| corner.* = .{ .x = vertices[index].position[0], .y = vertices[index].position[1], .z = vertices[index].position[2] };
    const across = V.cross3(V.sub(corners[1], corners[0]), V.sub(corners[2], corners[0]));
    if (V.length(across) < 1e-9) return;
    const outward = V.add(V.add(corners[0], corners[1]), corners[2]);
    const ordered = if (V.dot(across, outward) < 0) triangle else [3]u32{ triangle[0], triangle[2], triangle[1] };
    try indices.appendSlice(arena, &ordered);
}

fn measure(allocator: std.mem.Allocator, io: std.Io, backend: *Backend, meshes: Meshes, run: Run, out: *std.Io.Writer) !void {
    const gpu = backend.gpuContext();
    var manager = try Manager.init(allocator, io, gpu, null, root);
    defer manager.deinit();
    var assets: engine.AssetSet = .init(allocator, manager.assets());
    defer assets.deinit();
    var renderer: Renderer3D = try .init(allocator, gpu, .{ .measure = true, .detail_pixels = run.detail_pixels, .clusters = run.clusters });
    defer renderer.deinit();
    const output = try gpu.createOffscreenTarget(.{ .size = output_size, .format = .{ .color = .r8g8b8a8_srgb } });
    defer gpu.destroyOffscreenTarget(output);

    const group = try renderer.createGroup();
    renderer.setEnvironment(group, .{
        .ambient = .{ .r = 0.1, .g = 0.1, .b = 0.12, .a = 1 },
        .tonemap = .aces,
        .bloom = .{ .threshold = 1, .intensity = 0.3 },
    });
    var random: std.Random.DefaultPrng = .init(0x5eed);
    const rng = random.random();
    const extent = @as(f32, @floatFromInt(run.side)) * spacing;
    const half = extent / 2;

    _ = try renderer.addMesh(group, &assets, .{ .mesh = meshes.box }, place(.{ .x = 0, .y = -0.1, .z = 0 }, .{ .x = extent + 20, .y = 0.2, .z = extent + 20 }));
    for (0..run.side) |row| for (0..run.side) |column| {
        const x = (@as(f32, @floatFromInt(column)) + 0.5) * spacing - half;
        const z = (@as(f32, @floatFromInt(row)) + 0.5) * spacing - half;
        switch (run.scene) {
            .city, .small => {
                const height = 1 + rng.float(f32) * 7;
                const mesh = if (rng.uintLessThan(u32, 8) == 0) meshes.masked else meshes.box;
                _ = try renderer.addMesh(group, &assets, .{ .mesh = mesh }, place(.{ .x = x, .y = height / 2, .z = z }, .{ .x = 1.5, .y = height, .z = 1.5 }));
            },
            .dense => _ = try renderer.addMesh(group, &assets, .{ .mesh = meshes.sphere }, place(.{ .x = x, .y = 1, .z = z }, .{ .x = 1, .y = 1, .z = 1 })),
            .spheres => _ = try renderer.addMesh(group, &assets, .{ .mesh = meshes.baked_sphere }, place(.{ .x = x, .y = 1, .z = z }, .{ .x = 1, .y = 1, .z = 1 })),
        }
    };
    const toward = math.Vector.normalize(math.Vec3f{ .x = 0.4, .y = -1, .z = 0.3 });
    _ = try renderer.addLight(group, .{ .intensity = 3, .kind = .{ .directional = .{ .shadow = .{ .distance = 60 } } } }, (math.Transform3D{ .position = .{ .x = 0, .y = 0, .z = 0 }, .rotation = math.Quat.fromLookDirection(toward, .{ .x = 0, .y = 0, .z = 1 }) }).mat4());
    for (0..run.lights) |_| {
        const at: math.Vec3f = .{ .x = (rng.float(f32) - 0.5) * extent, .y = 0.5 + rng.float(f32) * 2.5, .z = (rng.float(f32) - 0.5) * extent };
        const light: Light = .{
            .color = .{ .r = 0.5 + rng.float(f32) * 0.5, .g = 0.5 + rng.float(f32) * 0.5, .b = 0.5 + rng.float(f32) * 0.5, .a = 1 },
            .intensity = 20,
            .kind = .{ .point = .{ .range = 6 } },
        };
        _ = try renderer.addLight(group, light, place(at, .{ .x = 1, .y = 1, .z = 1 }));
    }

    var cpu_times: std.ArrayList(u64) = .empty;
    defer cpu_times.deinit(allocator);
    var gpu_times: std.enums.EnumArray(Renderer3D.Pass, std.ArrayList(u64)) = .initFill(.empty);
    defer for (&gpu_times.values) |*times| times.deinit(allocator);
    var totals: std.ArrayList(u64) = .empty;
    defer totals.deinit(allocator);
    var last_read: ?u64 = null;

    for (0..warm_up_frames + measured_frames) |frame_index| {
        // Once round the city in the measured frames, low over the roofs, looking across them.
        const turn = @as(f32, @floatFromInt(frame_index)) / measured_frames * 2 * std.math.pi;
        const radius = half * 0.8;
        const eye: math.Vec3f = .{ .x = @cos(turn) * radius, .y = 9, .z = @sin(turn) * radius };
        const look = math.Vector.normalize(math.Vec3f{ .x = -eye.x, .y = -4, .z = -eye.z });
        const camera: engine.camera.Camera = .{ .perspective = .init(.{
            .projection = .{ .fov_y = std.math.degreesToRadians(60), .near = 0.1, .far = 400 },
            .transform = .{ .position = eye, .rotation = math.Quat.fromLookDirection(look, .{ .x = 0, .y = 1, .z = 0 }) },
        }) };

        const frame = try backend.beginRendering();
        errdefer backend.cancelFrame();
        const start = std.Io.Timestamp.now(io, .awake);
        try renderer.render(frame, group, camera, .{ .offscreen = output });
        const cpu = start.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds;
        try backend.endRendering();
        try backend.submit();
        // One frame at a time: a pass's time is from its start to its end, and the frame before running
        // beside it on the GPU would be counted in it.
        try backend.waitIdle();
        if (frame_index < warm_up_frames) continue;

        try cpu_times.append(allocator, @intCast(cpu));
        const stats = try renderer.readStats();
        const read = stats.gpu_frame orelse continue;
        if (last_read != null and read == last_read.?) continue;
        last_read = read;
        var total: u64 = 0;
        for (std.enums.values(Renderer3D.Pass)) |pass| if (stats.gpu_times.get(pass)) |time| {
            try gpu_times.getPtr(pass).append(allocator, @intCast(time.nanoseconds));
            total += @intCast(time.nanoseconds);
        };
        try totals.append(allocator, total);
    }
    try backend.waitIdle();
    const counts = renderer.readStats() catch unreachable;

    try out.print("{t:<7} {d:>6}  {d:>6.0}  {s:>8}   ", .{ run.scene, run.lights, run.detail_pixels, if (run.clusters) "yes" else "no" });
    for ([_]Renderer3D.Pass{ .shadow_cull, .shadow, .forward_cull, .forward, .bloom, .post }) |pass| try printSpread(out, gpu_times.getPtr(pass).items);
    try printSpread(out, totals.items);
    try out.print("{d:>8.2}    {d:>5}  {d:>6}  {d:>7}  {d:>9}  {d:>9}  {d:>17}\n", .{
        milliseconds(median(cpu_times.items)),
        counts.counts.forward.drawn,
        counts.counts.forward.culled,
        counts.counts.shadow.drawn,
        counts.counts.forward.clustered,
        counts.counts.forward.triangles,
        if (counts.clustered) |clustered| clustered.forward.triangles else 0,
    });
}

fn place(at: math.Vec3f, scale: math.Vec3f) math.Mat4f {
    return (math.Transform3D{ .position = at, .scale = scale }).mat4();
}

fn printSpread(out: *std.Io.Writer, times: []u64) !void {
    if (times.len == 0) return out.writeAll("     -        ");
    std.mem.sort(u64, times, {}, std.sort.asc(u64));
    const p95 = times[@min(times.len - 1, times.len * 95 / 100)];
    try out.print("{d:>5.2}/{d:<6.2} ", .{ milliseconds(median(times)), milliseconds(p95) });
}

/// Sorts `times`.
fn median(times: []u64) u64 {
    if (times.len == 0) return 0;
    std.mem.sort(u64, times, {}, std.sort.asc(u64));
    return times[times.len / 2];
}

fn milliseconds(nanoseconds: u64) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / std.time.ns_per_ms;
}
