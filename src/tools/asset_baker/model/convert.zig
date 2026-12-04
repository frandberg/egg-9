//! A glTF primitive into egg-9's space, with no C and no files: its vertices placed by their node, out
//! of glTF's right-handed space into egg-9's left-handed one, and welded into the mesh's buffer.
//!
//! **z mirrored is a relabeling.** glTF is right-handed, +y up and +z toward the viewer; egg-9 is
//! left-handed, +y up and +z away. Negating z describes the same points in egg-9's terms, so nothing
//! seen changes: a triangle counterclockwise from in front stays so (`asset.MeshLayout`), and its indices
//! keep their order. What a component-wise cross product says does change sign, so a tangent's `w`,
//! which picks a cross product's side, is negated.
//!
//! **A mirrored node is not a relabeling.** A node whose placement has a negative determinant mirrors
//! what it holds, which turns its triangles round, as glTF says: its winding is reversed so its fronts
//! stay in front, and its tangents' `w` follows the mirror.

const std = @import("std");
const builtin = @import("builtin");
const asset = @import("asset");

const Vertex = asset.MeshLayout.Vertex;

/// A primitive in glTF's space: one position per vertex, the rest `null` where the primitive has none,
/// and its triangles as indices, three to a triangle, each below the vertex count.
pub const Primitive = struct {
    positions: []const [3]f32,
    normals: ?[]const [3]f32 = null,
    /// glTF's: `cross(normal, tangent) * w` runs where its normal texture's green points, up the image.
    tangents: ?[]const [4]f32 = null,
    texcoords: ?[]const [2]f32 = null,
    indices: []const u32,
};

/// The primitive with a vertex per corner, in its triangles' order: what a value per triangle — a flat
/// normal, a tangent MikkTSpace makes per corner — needs. In `arena`.
pub fn unweld(arena: std.mem.Allocator, primitive: Primitive) std.mem.Allocator.Error!Primitive {
    const Gather = struct {
        fn gather(allocator: std.mem.Allocator, comptime T: type, values: ?[]const T, indices: []const u32) std.mem.Allocator.Error!?[]const T {
            const from = values orelse return null;
            const out = try allocator.alloc(T, indices.len);
            for (out, indices) |*value, index| value.* = from[index];
            return out;
        }
    };
    const corners = try arena.alloc(u32, primitive.indices.len);
    for (corners, 0..) |*corner, at| corner.* = @intCast(at);
    return .{
        .positions = (try Gather.gather(arena, [3]f32, primitive.positions, primitive.indices)).?,
        .normals = try Gather.gather(arena, [3]f32, primitive.normals, primitive.indices),
        .tangents = try Gather.gather(arena, [4]f32, primitive.tangents, primitive.indices),
        .texcoords = try Gather.gather(arena, [2]f32, primitive.texcoords, primitive.indices),
        .indices = corners,
    };
}

/// Each corner of an unwelded primitive (`unweld`) given its triangle's normal, toward the side its
/// corners go round counterclockwise, as glTF says of a primitive with none. A triangle of no area faces
/// +z. In `arena`.
pub fn makeFlatNormals(arena: std.mem.Allocator, positions: []const [3]f32) std.mem.Allocator.Error![]const [3]f32 {
    std.debug.assert(positions.len % 3 == 0);
    const normals = try arena.alloc([3]f32, positions.len);
    var at: usize = 0;
    while (at < positions.len) : (at += 3) {
        const a = positions[at];
        const normal = normalize(cross(subtract(positions[at + 1], a), subtract(positions[at + 2], a)), .{ 0, 0, 1 });
        @memset(normals[at..][0..3], normal);
    }
    return normals;
}

/// How far `positions` reach along each axis, largest less smallest. At least one position.
pub fn measureExtent(positions: []const [3]f32) [3]f32 {
    var low = positions[0];
    var high = positions[0];
    for (positions[1..]) |position| for (0..3) |axis| {
        low[axis] = @min(low[axis], position[axis]);
        high[axis] = @max(high[axis], position[axis]);
    };
    return subtract(high, low);
}

/// What `place` refuses: a position not finite once placed.
pub const PlaceError = std.mem.Allocator.Error || error{ModelValuesInvalid};

/// The mesh's vertices and indices, each vertex once: a vertex equal to one already in it, to the bit,
/// is that one.
pub const Mesh = struct {
    vertices: std.ArrayList(Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,
    found: std.AutoHashMapUnmanaged([12]u32, u32) = .empty,

    /// Adds `primitive` placed by `world`, glTF's column-major node matrix, its triangles appended to
    /// `indices`. A primitive with no tangents gets +x and a `w` of +1 in glTF's space, which nothing
    /// reads without a normal texture. A placement that flattens space draws nothing, and is skipped.
    /// In `arena`.
    pub fn place(self: *Mesh, arena: std.mem.Allocator, world: [16]f32, primitive: Primitive) PlaceError!void {
        const placement: Placement = .init(world);
        if (placement.isFlat()) return;
        const mirrored = placement.isMirrored();
        var corner: [3]u32 = undefined;
        for (primitive.indices, 0..) |index, at| {
            const vertex = placement.placeVertex(
                primitive.positions[index],
                if (primitive.normals) |normals| normals[index] else .{ 0, 0, 1 },
                if (primitive.tangents) |tangents| tangents[index] else .{ 1, 0, 0, 1 },
                if (primitive.texcoords) |texcoords| texcoords[index] else .{ 0, 0 },
            );
            for (vertex.position) |value| if (!std.math.isFinite(value)) return error.ModelValuesInvalid;
            corner[at % 3] = try self.weld(arena, vertex);
            if (at % 3 == 2) {
                const order: [3]u32 = if (mirrored) .{ corner[0], corner[2], corner[1] } else corner;
                try self.indices.appendSlice(arena, &order);
            }
        }
    }

    fn weld(self: *Mesh, arena: std.mem.Allocator, vertex: Vertex) std.mem.Allocator.Error!u32 {
        const entry = try self.found.getOrPut(arena, @as(*const [12]u32, @ptrCast(&vertex)).*);
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(self.vertices.items.len);
            try self.vertices.append(arena, vertex);
        }
        return entry.value_ptr.*;
    }
};

/// A node's placement, and what its normals and tangents are carried by.
pub const Placement = struct {
    world: [16]f32,
    /// The upper 3x3's columns crossed in pairs: the cofactor matrix's columns, which carry a normal.
    cofactors: [3][3]f32,
    determinant: f32,

    /// `world`, glTF's column-major node matrix.
    pub fn init(world: [16]f32) Placement {
        const columns: [3][3]f32 = .{ world[0..3].*, world[4..7].*, world[8..11].* };
        const cofactors: [3][3]f32 = .{ cross(columns[1], columns[2]), cross(columns[2], columns[0]), cross(columns[0], columns[1]) };
        return .{ .world = world, .cofactors = cofactors, .determinant = dot(columns[0], cofactors[0]) };
    }

    /// Whether it turns what it holds inside out, so a triangle's corners go round the other way.
    pub fn isMirrored(self: Placement) bool {
        return self.determinant < 0;
    }

    /// Whether it flattens space, so what it holds has no area.
    pub fn isFlat(self: Placement) bool {
        return self.determinant == 0;
    }

    /// `position`, in glTF's space under the node, placed and in egg-9's.
    pub fn placePoint(self: Placement, position: [3]f32) [3]f32 {
        const w = self.world;
        return relabel(add(self.carry(position), .{ w[12], w[13], w[14] }));
    }

    fn placeVertex(self: Placement, position: [3]f32, normal: [3]f32, tangent: [4]f32, texcoord: [2]f32) Vertex {
        // The inverse transpose, which keeps a normal square to its surface under any stretch, is the
        // cofactors over the determinant: normalized, only its sign is left.
        const sign: f32 = if (self.determinant < 0) -1 else 1;
        const cofactored = add(add(scale(self.cofactors[0], normal[0]), scale(self.cofactors[1], normal[1])), scale(self.cofactors[2], normal[2]));
        const carried_normal = normalize(scale(cofactored, sign), .{ 0, 0, 1 });
        const carried_tangent = normalize(self.carry(tangent[0..3].*), .{ 1, 0, 0 });
        const handedness: f32 = if (tangent[3] < 0) -1 else 1;
        return .{
            .position = self.placePoint(position),
            .u = texcoord[0],
            .normal = relabel(carried_normal),
            .v = texcoord[1],
            // The node's mirror turns the side, and the relabeling turns it once more.
            .tangent = relabel(carried_tangent) ++ [_]f32{-handedness * sign},
        };
    }

    /// A direction through the upper 3x3.
    fn carry(self: Placement, value: [3]f32) [3]f32 {
        const w = self.world;
        return .{
            w[0] * value[0] + w[4] * value[1] + w[8] * value[2],
            w[1] * value[0] + w[5] * value[1] + w[9] * value[2],
            w[2] * value[0] + w[6] * value[1] + w[10] * value[2],
        };
    }
};

/// glTF's coordinates of a point or a direction, in egg-9's.
fn relabel(value: [3]f32) [3]f32 {
    return .{ value[0], value[1], -value[2] };
}

fn add(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[0] + b[0], a[1] + b[1], a[2] + b[2] };
}

/// `a - b`, component by component.
pub fn subtract(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}

fn scale(a: [3]f32, factor: f32) [3]f32 {
    return .{ a[0] * factor, a[1] * factor, a[2] * factor };
}

/// The dot product of `a` and `b`.
pub fn dot(a: [3]f32, b: [3]f32) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

/// The cross product `a × b`.
pub fn cross(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

/// `value` at unit length, or `fallback` when it has none to keep or is not finite.
fn normalize(value: [3]f32, fallback: [3]f32) [3]f32 {
    const length = @sqrt(dot(value, value));
    if (!(length > 0) or !std.math.isFinite(length)) return fallback;
    return scale(value, 1 / length);
}

const identity: [16]f32 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

/// A unit quad in glTF's xy plane facing +z, its texture upright: u along +x, v down the image, along
/// -y. Corners counterclockwise from in front.
const quad: Primitive = .{
    .positions = &.{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 0 } },
    .normals = &.{ .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 }, .{ 0, 0, 1 } },
    // +u is +x, and green, up the image, is +y: cross(+z, +x) = +y, so w is +1.
    .tangents = &.{ .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 }, .{ 1, 0, 0, 1 } },
    .texcoords = &.{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } },
    .indices = &.{ 3, 2, 1, 1, 0, 3 },
};

/// What the bake's tests check its output by.
pub const testing = if (builtin.is_test) struct {
    /// What the format promises of every triangle and vertex: `cross(b - a, c - a)` against the normal,
    /// and `cross(normal, tangent) * w` along `up`, where the image's up lands in the world.
    pub fn expectFormatInvariants(vertices: []const Vertex, indices: []const u32, up: [3]f32) !void {
        var at: usize = 0;
        while (at < indices.len) : (at += 3) {
            const a = vertices[indices[at]];
            const b = vertices[indices[at + 1]];
            const c = vertices[indices[at + 2]];
            try std.testing.expect(dot(cross(subtract(b.position, a.position), subtract(c.position, a.position)), a.normal) < 0);
        }
        for (vertices) |vertex| {
            const green = scale(cross(vertex.normal, vertex.tangent[0..3].*), vertex.tangent[3]);
            for (green, up) |got, want| try std.testing.expectApproxEqAbs(want, got, 1e-6);
        }
    }
} else @compileError("convert.testing is for test builds");

test "a quad keeps its winding, faces -z, and its green points up the image" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mesh: Mesh = .{};
    try mesh.place(arena.allocator(), identity, quad);
    try std.testing.expectEqual(@as(usize, 4), mesh.vertices.items.len);
    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 2, 2, 3, 0 }, mesh.indices.items);
    // Facing glTF's +z, toward its viewer, is facing egg-9's -z.
    try std.testing.expectEqual([3]f32{ 0, 0, -1 }, mesh.vertices.items[0].normal);
    // Welded in the order first named — glTF's corners 3, 2, 1, 0 — with uv as the file had it.
    try std.testing.expectEqual([2]f32{ 1, 1 }, [2]f32{ mesh.vertices.items[1].u, mesh.vertices.items[1].v });
    try std.testing.expectEqual([2]f32{ 1, 0 }, [2]f32{ mesh.vertices.items[2].u, mesh.vertices.items[2].v });
    try testing.expectFormatInvariants(mesh.vertices.items, mesh.indices.items, .{ 0, 1, 0 });
}

test "a node mirrored in x reverses its winding and keeps its green up the image" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mirrored = identity;
    mirrored[0] = -1;
    var mesh: Mesh = .{};
    try mesh.place(arena.allocator(), mirrored, quad);
    try std.testing.expectEqualSlices(u32, &.{ 0, 2, 1, 2, 0, 3 }, mesh.indices.items);
    // Mirrored in x, the quad still faces glTF's +z; its u now runs along -x.
    try std.testing.expectEqual([3]f32{ 0, 0, -1 }, mesh.vertices.items[0].normal);
    try std.testing.expectEqual([3]f32{ -1, 0, 0 }, mesh.vertices.items[0].tangent[0..3].*);
    try testing.expectFormatInvariants(mesh.vertices.items, mesh.indices.items, .{ 0, 1, 0 });
}

test "a node turned, stretched and moved places points, and carries normals square to the surface" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A quarter turn about +x (y to z), x stretched by 2, moved to (5, 6, 7).
    const world: [16]f32 = .{ 2, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 5, 6, 7, 1 };
    var mesh: Mesh = .{};
    try mesh.place(arena.allocator(), world, quad);
    // glTF's corner 0, (0, 1, 0), welded fourth: (0·2 + 5, 6, 1 + 7) = (5, 6, 8), relabeled (5, 6, -8).
    try std.testing.expectEqual([3]f32{ 5, 6, -8 }, mesh.vertices.items[3].position);
    // The normal +z turns to glTF -y, the stretch along x leaving it square to the quad; relabeled -y.
    for (mesh.vertices.items[0].normal, [3]f32{ 0, -1, 0 }) |got, want| try std.testing.expectApproxEqAbs(want, got, 1e-6);
    // The image's up, +y, is turned to glTF +z, egg-9's -z.
    try testing.expectFormatInvariants(mesh.vertices.items, mesh.indices.items, .{ 0, 0, -1 });
}

test "a stretch keeps a slanted normal square to its surface, as a stretched direction would not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A triangle in the plane x + y = 1, its normal along (1, 1, 0); stretched by 2 along x the plane
    // is x/2 + y = 1, whose normal is along (1, 2, 0) — not (2, 1, 0), the normal stretched.
    const slanted: Primitive = .{
        .positions = &.{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 1, 0, 1 } },
        .normals = &.{ .{ 0.70710677, 0.70710677, 0 }, .{ 0.70710677, 0.70710677, 0 }, .{ 0.70710677, 0.70710677, 0 } },
        .indices = &.{ 0, 1, 2 },
    };
    var stretched = identity;
    stretched[0] = 2;
    var mesh: Mesh = .{};
    try mesh.place(arena.allocator(), stretched, slanted);
    const expected = normalize(.{ 1, 2, 0 }, .{ 0, 0, 0 });
    for (mesh.vertices.items[0].normal, expected) |got, want| try std.testing.expectApproxEqAbs(want, got, 1e-6);
}

test "flat normals face where the corners go round counterclockwise" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const corners = try unweld(arena.allocator(), quad);
    try std.testing.expectEqual(@as(usize, 6), corners.positions.len);
    try std.testing.expectEqual([3]f32{ 0, 0, 0 }, corners.positions[0]);
    const normals = try makeFlatNormals(arena.allocator(), corners.positions);
    for (normals) |normal| try std.testing.expectEqual([3]f32{ 0, 0, 1 }, normal);
    // A triangle of no area faces +z rather than having no normal.
    const degenerate = try makeFlatNormals(arena.allocator(), &.{ .{ 1, 1, 1 }, .{ 1, 1, 1 }, .{ 1, 1, 1 } });
    try std.testing.expectEqual([3]f32{ 0, 0, 1 }, degenerate[0]);
}

test "corners equal to the bit are welded back into one vertex" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mesh: Mesh = .{};
    try mesh.place(arena.allocator(), identity, try unweld(arena.allocator(), quad));
    try std.testing.expectEqual(@as(usize, 4), mesh.vertices.items.len);
    try std.testing.expectEqual(@as(usize, 6), mesh.indices.items.len);
}

test "a position placed past what a float holds is refused, and a flattening placement skipped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var huge = identity;
    huge[0] = std.math.floatMax(f32);
    huge[5] = std.math.floatMax(f32);
    var mesh: Mesh = .{};
    try std.testing.expectError(error.ModelValuesInvalid, mesh.place(arena.allocator(), huge, .{
        .positions = &.{ .{ 2, 0, 0 }, .{ 0, 2, 0 }, .{ 0, 0, 0 } },
        .indices = &.{ 0, 1, 2 },
    }));
    var flat = identity;
    flat[10] = 0;
    var none: Mesh = .{};
    try none.place(arena.allocator(), flat, quad);
    try std.testing.expectEqual(@as(usize, 0), none.indices.items.len);
}
