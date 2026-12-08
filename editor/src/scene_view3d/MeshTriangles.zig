//! The triangles of each mesh the 3D view picks against, read on the CPU from the mesh's baked buffer —
//! what the device holds is the GPU's alone — found as the asset manager finds them: through the
//! project's installed manifest (`asset.Manifest`) to the mesh's layout (`asset.MeshLayout`), and the
//! buffer beside it (`asset.makePagePath`), checked as a load checks it (`validateBuffer`). Each is read the
//! first time it is picked against and kept; one that cannot be read is said once and not tried again,
//! until the assets reload (`forgetAll`).

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const asset = @import("asset");

const math = engine.math;
const log = std.log.scoped(.editor);

const MeshTriangles = @This();

allocator: std.mem.Allocator,
io: std.Io,
/// Each mesh asked for: its triangles, or `null` for one that could not be read.
read: std.AutoHashMapUnmanaged(asset.MeshHandle, ?Triangles) = .empty,

/// A mesh's triangles in its own space: its vertices' positions, its indices, three a triangle, and its
/// submeshes with their boxes, each tested before its triangles.
pub const Triangles = struct {
    positions: []math.Vec3f,
    indices: []u32,
    submeshes: []Submesh,
    bounds: math.AABB3f,

    pub const Submesh = struct { first_index: u32, index_count: u32, bounds: math.AABB3f };

    fn deinit(self: Triangles, allocator: std.mem.Allocator) void {
        allocator.free(self.positions);
        allocator.free(self.indices);
        allocator.free(self.submeshes);
    }

    /// Where `ray`, in the mesh's own space, first meets one of its triangles, from either side, as the
    /// ray's `t`; `null` when it meets none. A submesh whose box the ray misses, or enters past a hit
    /// already found, is not looked into.
    pub fn intersect(self: *const Triangles, ray: math.Ray3f) ?f32 {
        if (ray.intersectBox(self.bounds) == null) return null;
        var nearest: ?f32 = null;
        for (self.submeshes) |submesh| {
            const entry = ray.intersectBox(submesh.bounds) orelse continue;
            if (nearest) |found| if (entry > found) continue;
            var at = submesh.first_index;
            while (at + 3 <= submesh.first_index + submesh.index_count) : (at += 3) {
                const corners = self.indices[at..][0..3];
                const t = ray.intersectTriangle(self.positions[corners[0]], self.positions[corners[1]], self.positions[corners[2]]) orelse continue;
                if (nearest == null or t < nearest.?) nearest = t;
            }
        }
        return nearest;
    }
};

pub fn init(allocator: std.mem.Allocator, io: std.Io) MeshTriangles {
    return .{ .allocator = allocator, .io = io };
}

pub fn deinit(self: *MeshTriangles) void {
    self.forgetAll();
    self.read.deinit(self.allocator);
}

/// Everything read forgotten — the assets reloaded, another project opened — so each mesh is read again.
pub fn forgetAll(self: *MeshTriangles) void {
    var it = self.read.valueIterator();
    while (it.next()) |held| if (held.*) |triangles| triangles.deinit(self.allocator);
    self.read.clearRetainingCapacity();
}

/// The triangles of `handle`, read from the artifacts installed under `root` — the directory of the
/// manifest — the first time it is asked for; `null` for a mesh the manifest does not name, not built
/// yet, or whose files cannot be read, which is logged once.
pub fn find(self: *MeshTriangles, root: []const u8, handle: asset.MeshHandle) std.mem.Allocator.Error!?*const Triangles {
    const slot = try self.read.getOrPut(self.allocator, handle);
    if (!slot.found_existing) slot.value_ptr.* = readTriangles(self.allocator, self.io, root, handle) catch |err| switch (err) {
        error.OutOfMemory => |e| {
            _ = self.read.remove(handle);
            return e;
        },
        else => null: {
            log.warn("mesh {f}: cannot read its triangles to pick it ({t}); it is picked by nothing until the assets reload", .{ handle, err });
            break :null null;
        },
    };
    return if (slot.value_ptr.*) |*triangles| triangles else null;
}

fn readTriangles(allocator: std.mem.Allocator, io: std.Io, root: []const u8, handle: asset.MeshHandle) !Triangles {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const manifest_path = try std.fs.path.join(arena, &.{ root, asset.manifest_file_name });
    const manifest = try asset.Manifest.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, manifest_path, arena, .limited(asset.max_source_bytes)));
    const entry = manifest.get(.{ .mesh = handle }) orelse return error.NotInManifest;
    // As the asset manager resolves it: absolute into the build cache, or under the root installed.
    const layout_path = if (std.fs.path.isAbsolute(entry.artifact_path)) entry.artifact_path else try std.fs.path.join(arena, &.{ root, entry.artifact_path });
    const layout = try asset.MeshLayout.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, layout_path, arena, .limited(asset.max_source_bytes)));
    const Vertex = asset.MeshLayout.Vertex;
    const buffer = try std.Io.Dir.cwd().readFileAlloc(io, try asset.makePagePath(arena, layout_path, layout.buffer), arena, .limited(layout.bufferSize() + 1));
    try layout.validateBuffer(buffer);

    // Copied out of the file's bytes, which promise no alignment; little-endian, as the device reads it.
    const vertices = try arena.alloc(Vertex, layout.vertex_count);
    @memcpy(std.mem.sliceAsBytes(vertices), buffer[0 .. vertices.len * @sizeOf(Vertex)]);
    const positions = try allocator.alloc(math.Vec3f, vertices.len);
    errdefer allocator.free(positions);
    for (positions, vertices) |*position, vertex| position.* = .{ .x = vertex.position[0], .y = vertex.position[1], .z = vertex.position[2] };
    const indices = try allocator.alloc(u32, layout.index_count);
    errdefer allocator.free(indices);
    @memcpy(std.mem.sliceAsBytes(indices), buffer[vertices.len * @sizeOf(Vertex) ..][0 .. indices.len * @sizeOf(u32)]);
    const submeshes = try allocator.alloc(Triangles.Submesh, layout.submeshes.len);
    // The full surface, as it is drawn up close: a click picks what it meets there.
    for (submeshes, layout.submeshes) |*out, submesh| out.* = .{ .first_index = submesh.levels[0].first_index, .index_count = submesh.levels[0].index_count, .bounds = toBox(submesh.bounds) };
    return .{ .positions = positions, .indices = indices, .submeshes = submeshes, .bounds = toBox(layout.bounds) };
}

fn toBox(bounds: asset.MeshLayout.Bounds) math.AABB3f {
    return .{
        .min = .{ .x = bounds.min[0], .y = bounds.min[1], .z = bounds.min[2] },
        .max = .{ .x = bounds.max[0], .y = bounds.max[1], .z = bounds.max[2] },
    };
}

/// An artifact root made in a test: a manifest and meshes written as a build installs them.
pub const testing = if (builtin.is_test) struct {
    /// A square one unit a side in the plane z = 0, facing -z.
    pub const quad: []const math.Vec3f = &.{ .{ .x = -0.5, .y = -0.5, .z = 0 }, .{ .x = 0.5, .y = -0.5, .z = 0 }, .{ .x = 0.5, .y = 0.5, .z = 0 }, .{ .x = -0.5, .y = 0.5, .z = 0 } };
    pub const quad_indices: []const u32 = &.{ 0, 1, 2, 2, 3, 0 };
    /// One triangle, its right angle at the origin, its box the square from 0 to 1 — half of it empty.
    pub const triangle: []const math.Vec3f = &.{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = 1, .y = 0, .z = 0 }, .{ .x = 0, .y = 1, .z = 0 } };
    pub const triangle_indices: []const u32 = &.{ 0, 1, 2 };

    pub const Root = struct {
        tmp: std.testing.TmpDir,
        arena: std.heap.ArenaAllocator,
        manifest: asset.Manifest = .{},
        path: []const u8,

        pub fn init() !Root {
            var tmp = std.testing.tmpDir(.{});
            errdefer tmp.cleanup();
            var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
            errdefer arena.deinit();
            const path = try std.fs.path.join(arena.allocator(), &.{ ".zig-cache", "tmp", &tmp.sub_path });
            return .{ .tmp = tmp, .arena = arena, .path = path };
        }

        pub fn deinit(self: *Root) void {
            self.arena.deinit();
            self.tmp.cleanup();
        }

        /// What a mesh's clusters add to its buffer: their vertices, as indices after its own, the
        /// clusters, and their triangles.
        pub const Clustered = struct {
            vertices: []const u32,
            clusters: []const asset.MeshLayout.Cluster,
            triangles: []const asset.MeshLayout.ClusterTriangle,
        };

        /// A mesh of `positions` and `indices`, one submesh, cut into `clustered`'s clusters when given,
        /// written as `<name>.json` and `<name>.bin` under `handle`, and the manifest written again.
        pub fn addMesh(self: *Root, name: []const u8, handle: asset.MeshHandle, positions: []const math.Vec3f, indices: []const u32, clustered: ?Clustered) !void {
            const arena = self.arena.allocator();
            const io = std.testing.io;
            const vertices = try arena.alloc(asset.MeshLayout.Vertex, positions.len);
            var bounds: asset.MeshLayout.Bounds = .{ .min = @splat(std.math.inf(f32)), .max = @splat(-std.math.inf(f32)) };
            for (vertices, positions) |*vertex, p| {
                vertex.* = .{ .position = .{ p.x, p.y, p.z }, .u = 0, .normal = .{ 0, 0, -1 }, .v = 0, .tangent = .{ 1, 0, 0, 1 } };
                for (vertex.position, 0..) |value, axis| {
                    bounds.min[axis] = @min(bounds.min[axis], value);
                    bounds.max[axis] = @max(bounds.max[axis], value);
                }
            }
            const added: Clustered = clustered orelse .{ .vertices = &.{}, .clusters = &.{}, .triangles = &.{} };
            const buffer = try std.mem.concat(arena, u8, &.{ std.mem.sliceAsBytes(vertices), std.mem.sliceAsBytes(indices), std.mem.sliceAsBytes(added.vertices), std.mem.sliceAsBytes(added.clusters), std.mem.sliceAsBytes(added.triangles) });
            const layout: asset.MeshLayout = .{
                .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
                .vertex_count = @intCast(positions.len),
                .index_count = @intCast(indices.len + added.vertices.len),
                .cluster_count = @intCast(added.clusters.len),
                .cluster_triangle_count = @intCast(added.triangles.len),
                .bounds = bounds,
                .submeshes = try arena.dupe(asset.MeshLayout.Submesh, &.{.{
                    .levels = &.{.{ .first_index = 0, .index_count = @intCast(indices.len) }},
                    .clusters = if (added.clusters.len == 0) null else .{ .first = 0, .count = @intCast(added.clusters.len) },
                    .material = 0,
                    .bounds = bounds,
                }}),
                .materials = &.{.{}},
                .textures = &.{},
            };
            var written: std.Io.Writer.Allocating = .init(arena);
            try layout.write(&written.writer);
            try self.tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .data = written.written() });
            try self.tmp.dir.writeFile(io, .{ .sub_path = layout.buffer, .data = buffer });
            try self.manifest.entries.put(arena, .{ .mesh = handle }, .{ .artifact_path = try std.fmt.allocPrint(arena, "{s}.json", .{name}), .metadata = .{ .mesh = .{} } });
            var manifest: std.Io.Writer.Allocating = .init(arena);
            try self.manifest.write(&manifest.writer);
            try self.tmp.dir.writeFile(io, .{ .sub_path = asset.manifest_file_name, .data = manifest.written() });
        }
    };
} else @compileError("MeshTriangles.testing is for test builds");

test "a mesh's triangles are read from its artifacts once, and one the manifest lacks is said once" {
    var root: testing.Root = try .init();
    defer root.deinit();
    const quad: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);
    try root.addMesh("quad", quad, testing.quad, testing.quad_indices, null);
    var triangles: MeshTriangles = .init(std.testing.allocator, std.testing.io);
    defer triangles.deinit();
    const found = (try triangles.find(root.path, quad)).?;
    try std.testing.expectEqualSlices(u32, testing.quad_indices, found.indices);
    try std.testing.expectEqual(testing.quad[2], found.positions[2]);
    try std.testing.expectEqual(found, (try triangles.find(root.path, quad)).?);
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectEqual(@as(?*const Triangles, null), try triangles.find(root.path, .fromInt(0x00000000_0000_4000_8000_000000000002)));
}

test "a mesh cut into clusters is read for picking: its buffer holds them after its indices" {
    var root: testing.Root = try .init();
    defer root.deinit();
    const quad: asset.MeshHandle = .fromInt(0x00000000_0000_4000_8000_000000000001);
    // The quad's two triangles, one cluster of the full surface over its four vertices.
    const cluster: asset.MeshLayout.Cluster = .{ .bounds = .{ 0, 0, 0, 1 }, .sphere = .{ 0, 0, 0, 1 }, .parent_sphere = .{ 0, 0, 0, 1 }, .deviation = 0, .parent_deviation = std.math.floatMax(f32), .first_index = @intCast(testing.quad_indices.len), .vertex_count = 4, .first_triangle = 0, .triangle_count = 2 };
    const corners = testing.quad_indices;
    try root.addMesh("quad", quad, testing.quad, testing.quad_indices, .{
        .vertices = &.{ 0, 1, 2, 3 },
        .clusters = &.{cluster},
        .triangles = &.{ .{ @intCast(corners[0]), @intCast(corners[1]), @intCast(corners[2]), 0 }, .{ @intCast(corners[3]), @intCast(corners[4]), @intCast(corners[5]), 0 } },
    });
    var triangles: MeshTriangles = .init(std.testing.allocator, std.testing.io);
    defer triangles.deinit();
    const found = (try triangles.find(root.path, quad)).?;
    const level = found.submeshes[0];
    try std.testing.expectEqualSlices(u32, testing.quad_indices, found.indices[level.first_index..][0..level.index_count]);
}

test "a ray meets a mesh at its nearest triangle, and not where only its box is" {
    const positions = testing.triangle;
    var submeshes = [_]Triangles.Submesh{.{ .first_index = 0, .index_count = 3, .bounds = .{ .min = .{ .x = 0, .y = 0, .z = 0 }, .max = .{ .x = 1, .y = 1, .z = 0 } } }};
    var points = positions[0..3].*;
    var corners = testing.triangle_indices[0..3].*;
    const mesh: Triangles = .{ .positions = &points, .indices = &corners, .submeshes = &submeshes, .bounds = submeshes[0].bounds };
    // Through (0.2, 0.2), inside the triangle, from 4 in front: t 4.
    try std.testing.expectApproxEqAbs(@as(f32, 4), mesh.intersect(.{ .origin = .{ .x = 0.2, .y = 0.2, .z = -4 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }).?, 1e-5);
    // Through (0.9, 0.9): inside the box, past the triangle's long edge.
    try std.testing.expectEqual(@as(?f32, null), mesh.intersect(.{ .origin = .{ .x = 0.9, .y = 0.9, .z = -4 }, .direction = .{ .x = 0, .y = 0, .z = 1 } }));
}
