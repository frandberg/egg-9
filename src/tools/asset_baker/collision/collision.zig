//! A glTF 2.0 model baked into an `asset.CollisionMeshLayout`: every triangle its default scene shows,
//! placed by its node in egg-9's space (`model/convert.zig`), its corners welded by position, each edge
//! marked real or not, and a tree of boxes built over them (`tree.zig`).
//!
//! Only the shape is read — materials, normals and texture coordinates are a drawn mesh's. What cannot
//! be read as triangles is refused by name, as the drawn mesh's bake refuses it.

const std = @import("std");
const asset = @import("asset");

const Gltf = @import("../model/Gltf.zig");
const convert = @import("../model/convert.zig");
const tree = @import("tree.zig");

const Layout = asset.CollisionMeshLayout;

/// What `bake` fails with, beside what opening the model and reading its files do.
pub const BakeError = Gltf.OpenError || error{
    /// The model requires an extension, which the baker supports none of.
    ModelExtensionUnsupported,
    /// It has no scene to show.
    ModelHasNoScene,
    /// A primitive of points, lines, strips or fans.
    ModelPrimitiveNotTriangles,
    /// A position that is no finite number, placed or not, or positions spanning more than a float holds.
    ModelValuesInvalid,
    /// More corners or triangles than a `u32` counts.
    ModelTooLarge,
    /// Its scene has no triangle with an area.
    ModelHasNoTriangles,
};

pub const Baked = struct {
    layout: Layout,
    /// The layout's buffer file.
    buffer: []const u8,
};

/// The angle past which a convex fold is a real edge, as its cosine: 5°. A floor modeled with gentle
/// rises and falls slides as a floor; a step's lip, a crate's edge, is an edge.
pub const edge_cos = 0.9961947;

/// Bakes `source`, a `.gltf` or `.glb` file, reading what it names beside it through `files`, its buffer
/// named `<name>.bin`. Everything returned is in `arena`, the same bytes for the same model every bake.
pub fn bake(arena: std.mem.Allocator, source: []const u8, files: Gltf.Files, name: []const u8) BakeError!Baked {
    const model = try Gltf.open(source, files);
    defer model.close();
    if (model.countRequiredExtensions() > 0) return error.ModelExtensionUnsupported;
    const scene = model.findScene() orelse return error.ModelHasNoScene;

    var positions: std.ArrayList([3]f32) = .empty;
    var triangles: std.ArrayList([3]u32) = .empty;
    for (try model.listScenePrimitives(arena, scene)) |placed| {
        const info = model.primitive(placed.mesh, placed.index);
        if (info.triangles == 0) return error.ModelPrimitiveNotTriangles;
        // Checked before anything is read: a count past a `u32` would be read in full first.
        const index_count = if (info.indexed != 0) info.index_count else info.vertex_count;
        if (info.vertex_count > std.math.maxInt(u32) - positions.items.len or
            index_count / 3 > std.math.maxInt(u32) - triangles.items.len) return error.ModelTooLarge;
        if (index_count % 3 != 0) return error.ModelInvalid;
        if (index_count == 0) continue;
        const read = try model.readAttribute(arena, placed.mesh, placed.index, .position, info.vertex_count);
        const indices = if (info.indexed != 0) try model.readIndices(arena, placed.mesh, placed.index, index_count) else blk: {
            const sequence = try arena.alloc(u32, index_count);
            for (sequence, 0..) |*index, at| index.* = @intCast(at);
            break :blk sequence;
        };
        for (indices) |index| if (index >= info.vertex_count) return error.ModelInvalid;
        const placement: convert.Placement = .init(placed.world);
        // A placement that flattens space leaves no area to collide with.
        if (placement.isFlat()) continue;
        const first: u32 = @intCast(positions.items.len);
        for (read) |position| {
            const at = placement.placePoint(position);
            for (position ++ at) |value| if (!std.math.isFinite(value)) return error.ModelValuesInvalid;
            try positions.append(arena, at);
        }
        var at: usize = 0;
        while (at < indices.len) : (at += 3) {
            const corners: [3]u32 = .{ first + indices[at], first + indices[at + 1], first + indices[at + 2] };
            // A mirrored node turns its triangles inside out: their corners go round the other way.
            try triangles.append(arena, if (placement.isMirrored()) .{ corners[0], corners[2], corners[1] } else corners);
        }
    }
    if (positions.items.len > 0) {
        for (convert.measureExtent(positions.items)) |extent| if (!std.math.isFinite(extent)) return error.ModelValuesInvalid;
    }
    const built = try build(arena, positions.items, triangles.items);
    var buffer: std.Io.Writer.Allocating = .init(arena);
    Layout.writeBuffer(built.parts, &buffer.writer) catch return error.OutOfMemory;
    return .{
        .layout = .{
            .buffer = try std.fmt.allocPrint(arena, "{s}.bin", .{name}),
            .vertex_count = @intCast(built.parts.positions.len),
            .triangle_count = @intCast(built.parts.triangles.len),
            .node_count = @intCast(built.parts.nodes.len),
            .bounds = .{ .min = built.parts.nodes[0].min, .max = built.parts.nodes[0].max },
        },
        .buffer = buffer.written(),
    };
}

pub const Built = struct {
    /// What the buffer holds, the triangles in the tree's order.
    parts: Layout.Parts,
};

/// The collision mesh of `triangles`, each three indices into `positions`, outward where their corners
/// go round counterclockwise seen from outside: corners welded by position, triangles of no area and
/// triangles named twice left out, each edge marked, the tree built. In `arena`.
pub fn build(arena: std.mem.Allocator, positions: []const [3]f32, triangles: []const [3]u32) (std.mem.Allocator.Error || error{ModelHasNoTriangles})!Built {
    // Welded by the bits, with -0 as 0: two corners at one place are one.
    var welded: std.ArrayList([3]f32) = .empty;
    var found: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    const remap = try arena.alloc(u32, positions.len);
    for (positions, remap) |position, *to| {
        var key: [3]f32 = position;
        for (&key) |*value| if (value.* == 0) {
            value.* = 0;
        };
        const entry = try found.getOrPut(arena, @bitCast(key));
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(welded.items.len);
            try welded.append(arena, key);
        }
        to.* = entry.value_ptr.*;
    }

    var kept: std.ArrayList([3]u32) = .empty;
    var named: std.AutoHashMapUnmanaged([3]u32, void) = .empty;
    for (triangles) |triangle| {
        const corners: [3]u32 = .{ remap[triangle[0]], remap[triangle[1]], remap[triangle[2]] };
        if (corners[0] == corners[1] or corners[1] == corners[2] or corners[2] == corners[0]) continue;
        if (hasNoArea(welded.items, corners)) continue;
        // Named twice, either way round, is one triangle: a face drawn on both sides collides as one.
        var sorted = corners;
        std.mem.sort(u32, &sorted, {}, std.sort.asc(u32));
        if ((try named.getOrPut(arena, sorted)).found_existing) continue;
        try kept.append(arena, corners);
    }
    if (kept.items.len == 0) return error.ModelHasNoTriangles;

    const edges = try markEdges(arena, welded.items, kept.items);
    const built = try tree.build(arena, welded.items, kept.items);
    const ordered = try arena.alloc([3]u32, kept.items.len);
    const ordered_edges = try arena.alloc(u8, kept.items.len);
    for (built.order, ordered, ordered_edges) |from, *triangle, *edge| {
        triangle.* = kept.items[from];
        edge.* = edges[from];
    }
    return .{ .parts = .{ .positions = welded.items, .triangles = ordered, .nodes = built.nodes, .edges = ordered_edges } };
}

/// Whether the triangle is too thin to have a side: its area against its longest edge's square less
/// than a float tells apart. Measured in `f64`, which holds the square of any `f32` length.
fn hasNoArea(positions: []const [3]f32, corners: [3]u32) bool {
    var edges: [3][3]f64 = undefined;
    for (0..3) |at| for (0..3) |axis| {
        edges[at][axis] = @as(f64, positions[corners[(at + 1) % 3]][axis]) - positions[corners[at]][axis];
    };
    var longest: f64 = 0;
    for (edges) |edge| longest = @max(longest, edge[0] * edge[0] + edge[1] * edge[1] + edge[2] * edge[2]);
    const ab = edges[0];
    const ac: [3]f64 = .{ -edges[2][0], -edges[2][1], -edges[2][2] };
    const normal: [3]f64 = .{ ab[1] * ac[2] - ab[2] * ac[1], ab[2] * ac[0] - ab[0] * ac[2], ab[0] * ac[1] - ab[1] * ac[0] };
    const area = @sqrt(normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2]);
    return !(area > 1e-6 * longest);
}

/// Each triangle's edge byte: bit `i` set when its edge from corner `i` is real — it bounds the triangle
/// alone, more than two triangles meet along it, its two triangles are wound against each other so
/// neither says which side is out, or they fold away from each other past `edge_cos`.
fn markEdges(arena: std.mem.Allocator, positions: []const [3]f32, triangles: []const [3]u32) std.mem.Allocator.Error![]u8 {
    const Side = struct { triangle: u32, slot: u2 };
    const Sides = struct { first: Side, second: ?Side = null, more: bool = false };
    var sides: std.AutoHashMapUnmanaged([2]u32, Sides) = .empty;
    for (triangles, 0..) |triangle, at| for (0..3) |slot| {
        const a = triangle[slot];
        const b = triangle[(slot + 1) % 3];
        const side: Side = .{ .triangle = @intCast(at), .slot = @intCast(slot) };
        const entry = try sides.getOrPut(arena, .{ @min(a, b), @max(a, b) });
        if (!entry.found_existing) {
            entry.value_ptr.* = .{ .first = side };
        } else if (entry.value_ptr.second == null) {
            entry.value_ptr.second = side;
        } else {
            entry.value_ptr.more = true;
        }
    };
    const edges = try arena.alloc(u8, triangles.len);
    @memset(edges, 0);
    var iterator = sides.iterator();
    while (iterator.next()) |entry| {
        const both = entry.value_ptr.*;
        const real = if (both.second) |second| both.more or isRealFold(positions, triangles, both.first.triangle, both.first.slot, second.triangle, second.slot) else true;
        if (!real) continue;
        edges[both.first.triangle] |= @as(u8, 1) << both.first.slot;
        if (both.second) |second| edges[second.triangle] |= @as(u8, 1) << second.slot;
    }
    return edges;
}

/// Whether two triangles sharing an edge fold away from each other past `edge_cos`, or are wound so
/// neither says which side is out.
fn isRealFold(positions: []const [3]f32, triangles: []const [3]u32, first: u32, first_slot: u2, second: u32, second_slot: u2) bool {
    const one = triangles[first];
    const other = triangles[second];
    // Wound as one surface, the two run along their edge in opposite directions.
    if (one[first_slot] == other[second_slot]) return true;
    const normal = outwardNormal(positions, one);
    const other_normal = outwardNormal(positions, other);
    const opposite = positions[other[(@as(usize, second_slot) + 2) % 3]];
    const convex = dot(normal, subtract(opposite, positions[one[first_slot]])) < 0;
    return convex and dot(normal, other_normal) < edge_cos;
}

/// The triangle's outward unit normal: `cross(c - a, b - a)`.
fn outwardNormal(positions: []const [3]f32, triangle: [3]u32) [3]f32 {
    const a = positions[triangle[0]];
    const normal = cross(subtract(positions[triangle[2]], a), subtract(positions[triangle[1]], a));
    const length = @sqrt(dot(normal, normal));
    return .{ normal[0] / length, normal[1] / length, normal[2] / length };
}

fn subtract(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}

fn dot(a: [3]f32, b: [3]f32) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

fn cross(a: [3]f32, b: [3]f32) [3]f32 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

const test_model = @import("../model/test_model.zig");

/// The edge of `parts`' triangle whose corners are at `a` and `b`, whichever triangle has it first:
/// whether it is real.
fn isEdgeReal(parts: Layout.Parts, a: [3]f32, b: [3]f32) bool {
    for (parts.triangles, parts.edges) |triangle, edges| for (0..3) |slot| {
        const from = parts.positions[triangle[slot]];
        const to = parts.positions[triangle[(slot + 1) % 3]];
        const matches = (std.meta.eql(from, a) and std.meta.eql(to, b)) or (std.meta.eql(from, b) and std.meta.eql(to, a));
        if (matches) return edges & (@as(u8, 1) << @intCast(slot)) != 0;
    };
    unreachable;
}

/// A unit quad on y = 0 facing up, as two triangles named by six corners, as a drawn mesh's seam splits
/// them.
const floor_positions = [_][3]f32{ .{ 0, 0, 0 }, .{ 0, 0, 1 }, .{ 1, 0, 1 }, .{ 0, 0, 0 }, .{ 1, 0, 1 }, .{ 1, 0, 0 } };
const floor_triangles = [_][3]u32{ .{ 0, 2, 1 }, .{ 3, 5, 4 } };

test "corners at one place are one corner, whichever triangle named them, -0 as 0" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var positions = floor_positions;
    positions[3] = .{ -0.0, 0, -0.0 };
    const built = try build(arena.allocator(), &positions, &floor_triangles);
    try std.testing.expectEqual(@as(usize, 4), built.parts.positions.len);
    try std.testing.expectEqual(@as(usize, 2), built.parts.triangles.len);
}

test "a flat floor's diagonal is not a real edge, and its sides are" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const parts = (try build(arena.allocator(), &floor_positions, &floor_triangles)).parts;
    try std.testing.expect(!isEdgeReal(parts, .{ 0, 0, 0 }, .{ 1, 0, 1 }));
    try std.testing.expect(isEdgeReal(parts, .{ 0, 0, 0 }, .{ 0, 0, 1 }));
    try std.testing.expect(isEdgeReal(parts, .{ 1, 0, 0 }, .{ 1, 0, 1 }));
}

/// A unit cube's corner, by its bits: x, y and z.
fn cubeCorner(bits: u3) [3]f32 {
    return .{ @floatFromInt(bits & 1), @floatFromInt((bits >> 1) & 1), @floatFromInt((bits >> 2) & 1) };
}

test "a cube's twelve edges are real and no face's diagonal is" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var positions: [8][3]f32 = undefined;
    for (&positions, 0..) |*position, bits| position.* = cubeCorner(@intCast(bits));
    // Each face's corners in the order that makes `cross(c - a, b - a)` point out: -x, +x, -y, +y, -z, +z.
    const faces = [6][4]u32{ .{ 0, 2, 6, 4 }, .{ 1, 5, 7, 3 }, .{ 0, 4, 5, 1 }, .{ 2, 3, 7, 6 }, .{ 0, 1, 3, 2 }, .{ 4, 6, 7, 5 } };
    var triangles: [12][3]u32 = undefined;
    for (faces, 0..) |face, at| {
        triangles[at * 2] = .{ face[0], face[1], face[2] };
        triangles[at * 2 + 1] = .{ face[0], face[2], face[3] };
    }
    const parts = (try build(arena.allocator(), &positions, &triangles)).parts;
    var real: u32 = 0;
    for (parts.triangles, parts.edges) |triangle, edges| for (0..3) |slot| {
        const a = parts.positions[triangle[slot]];
        const b = parts.positions[triangle[(slot + 1) % 3]];
        // A cube's edge changes one coordinate; a face's diagonal two.
        var differ: u32 = 0;
        for (a, b) |p, q| differ += @intFromBool(p != q);
        const is_real = edges & (@as(u8, 1) << @intCast(slot)) != 0;
        try std.testing.expectEqual(differ == 1, is_real);
        real += @intFromBool(is_real);
    };
    // Twelve edges, each a side of two triangles.
    try std.testing.expectEqual(@as(u32, 24), real);
}

test "a concave fold is not a real edge, a convex one is, and a slight convex fold is not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // A floor from z = 0 to 1, and beyond z = 1 a second face at an angle about the edge x = 0..1, z = 1.
    const fold = struct {
        fn make(allocator: std.mem.Allocator, angle: f32) !Layout.Parts {
            // Turned up (positive) is concave seen from above, down convex.
            const far: [3]f32 = .{ 0, @sin(angle), 1 + @cos(angle) };
            const far_x: [3]f32 = .{ 1, @sin(angle), 1 + @cos(angle) };
            const positions = [_][3]f32{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 1, 0, 1 }, .{ 0, 0, 1 }, far, far_x };
            // Both faces outward upward.
            const triangles = [_][3]u32{ .{ 0, 2, 3 }, .{ 0, 1, 2 }, .{ 3, 5, 4 }, .{ 3, 2, 5 } };
            return (try build(allocator, &positions, &triangles)).parts;
        }
    };
    const edge: [2][3]f32 = .{ .{ 0, 0, 1 }, .{ 1, 0, 1 } };
    const a = arena.allocator();
    try std.testing.expect(!isEdgeReal(try fold.make(a, std.math.degreesToRadians(40)), edge[0], edge[1]));
    try std.testing.expect(isEdgeReal(try fold.make(a, std.math.degreesToRadians(-40)), edge[0], edge[1]));
    try std.testing.expect(!isEdgeReal(try fold.make(a, std.math.degreesToRadians(-3)), edge[0], edge[1]));
    try std.testing.expect(isEdgeReal(try fold.make(a, std.math.degreesToRadians(-8)), edge[0], edge[1]));
}

test "a triangle of no area, and one named twice either way round, are left out; none left is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const positions = floor_positions ++ [_][3]f32{ .{ 2, 0, 0 }, .{ 3, 0, 0 } };
    // The first triangle again, the other way round; a corner named twice; three corners in a line.
    const triangles = floor_triangles ++ [_][3]u32{ .{ 2, 1, 0 }, .{ 0, 0, 1 }, .{ 5, 6, 7 } };
    const built = try build(arena.allocator(), &positions, &triangles);
    try std.testing.expectEqual(@as(usize, 2), built.parts.triangles.len);
    try std.testing.expectError(error.ModelHasNoTriangles, build(arena.allocator(), &positions, &.{ .{ 5, 6, 7 }, .{ 0, 3, 1 } }));
}

/// `count` triangles scattered at random, of every size and slant.
fn scatter(allocator: std.mem.Allocator, random: std.Random, count: usize, spread: f32) !struct { positions: [][3]f32, triangles: [][3]u32 } {
    const positions = try allocator.alloc([3]f32, count * 3);
    const triangles = try allocator.alloc([3]u32, count);
    for (triangles, 0..) |*triangle, at| {
        const center: [3]f32 = .{ (random.float(f32) - 0.5) * spread, (random.float(f32) - 0.5) * spread, (random.float(f32) - 0.5) * spread };
        for (0..3) |corner| {
            positions[at * 3 + corner] = .{ center[0] + random.float(f32) * 2 - 1, center[1] + random.float(f32) * 2 - 1, center[2] + random.float(f32) * 2 - 1 };
        }
        triangle.* = .{ @intCast(at * 3), @intCast(at * 3 + 1), @intCast(at * 3 + 2) };
    }
    return .{ .positions = positions, .triangles = triangles };
}

/// `parts` written and checked as a load checks it, against a layout of their counts.
fn expectAccepted(allocator: std.mem.Allocator, parts: Layout.Parts) ![]const u8 {
    var written: std.Io.Writer.Allocating = .init(allocator);
    try Layout.writeBuffer(parts, &written.writer);
    const layout: Layout = .{
        .buffer = "test.bin",
        .vertex_count = @intCast(parts.positions.len),
        .triangle_count = @intCast(parts.triangles.len),
        .node_count = @intCast(parts.nodes.len),
        .bounds = .{ .min = parts.nodes[0].min, .max = parts.nodes[0].max },
    };
    try layout.validate();
    try layout.validateBuffer(written.written());
    return written.written();
}

test "the tree holds every triangle once inside its boxes, leaves of at most four, the same every bake" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var prng: std.Random.DefaultPrng = .init(11);
    const soup = try scatter(a, prng.random(), 2000, 60);
    const built = try build(a, soup.positions, soup.triangles);
    const bytes = try expectAccepted(a, built.parts);
    for (built.parts.nodes) |node| try std.testing.expect(node.count <= tree.max_leaf);
    // Not a list: an even scatter gives a tree about as deep as halving would.
    var deepest: u32 = 0;
    try measureDepth(built.parts.nodes, 0, 1, &deepest);
    try std.testing.expect(deepest <= 16);
    const again = try build(a, soup.positions, soup.triangles);
    try std.testing.expectEqualSlices(u8, bytes, try expectAccepted(a, again.parts));
}

fn measureDepth(nodes: []const Layout.Node, at: u32, depth: u32, deepest: *u32) !void {
    deepest.* = @max(deepest.*, depth);
    if (nodes[at].isLeaf()) return;
    try measureDepth(nodes, at + 1, depth + 1, deepest);
    try measureDepth(nodes, nodes[at].first, depth + 1, deepest);
}

/// `model` built and baked, named `model`.
fn bakeModel(model: test_model.TestModel, arena: std.mem.Allocator) !Baked {
    return bake(arena, (try model.build(arena)).file, .none, "model");
}

test "a model bakes to a layout and buffer a load accepts, outward as it was drawn" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // The test model's quad faces glTF's +z, which is egg-9's -z; under a node mirrored in x, still.
    for ([_][]const u8{ "[{\"mesh\":0}]", "[{\"mesh\":0,\"scale\":[-1,1,1]}]" }) |nodes| {
        const baked = try bakeModel(.{ .nodes = nodes }, a);
        try std.testing.expectEqualStrings("model.bin", baked.layout.buffer);
        try std.testing.expectEqual(@as(u32, 4), baked.layout.vertex_count);
        try std.testing.expectEqual(@as(u32, 2), baked.layout.triangle_count);
        const bytes = try a.alignedAlloc(u8, .@"4", baked.buffer.len);
        @memcpy(bytes, baked.buffer);
        try baked.layout.validateBuffer(bytes);
        const parts = baked.layout.split(bytes);
        for (parts.triangles) |triangle| try std.testing.expect(outwardNormal(parts.positions, triangle)[2] < -0.99);
    }
}

test "what cannot be read as triangles is refused by name" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.ModelInvalid, bakeModel(.{ .indices = &.{ 0, 1, 4 } }, a));
    try std.testing.expectError(error.ModelInvalid, bakeModel(.{ .indices = &.{ 0, 1, 2, 3 } }, a));
    try std.testing.expectError(error.ModelExtensionUnsupported, bakeModel(.{ .extra = ",\"extensionsRequired\":[\"KHR_draco_mesh_compression\"],\"extensionsUsed\":[\"KHR_draco_mesh_compression\"]" }, a));
    try std.testing.expectError(error.ModelHasNoTriangles, bakeModel(.{ .nodes = "[{}]" }, a));
    // Every corner on one line: triangles, but none with an area.
    try std.testing.expectError(error.ModelHasNoTriangles, bakeModel(.{ .positions = &.{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 2, 0, 0 }, .{ 3, 0, 0 } } }, a));
    try std.testing.expectError(error.ModelPrimitiveNotTriangles, bakeModel(.{ .mode = 1 }, a));
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(.{ .positions = &.{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ 1, 0, 0 }, .{ 0, std.math.inf(f32), 0 } } }, a));
    const max = std.math.floatMax(f32);
    try std.testing.expectError(error.ModelValuesInvalid, bakeModel(.{ .positions = &.{ .{ -max, 1, 0 }, .{ max, 1, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 0 } } }, a));
}

test "any model the fuzzer chooses and edits bakes to a collision mesh a load accepts, or is refused" {
    // The corpus's empty input is the test model's quad under a mirrored child, every value its
    // typical one and no byte edited.
    try std.testing.fuzz({}, bakeChosenModel, .{ .corpus = &.{""} });
}

fn bakeChosenModel(_: void, smith: *std.testing.Smith) anyerror!void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const quad: test_model.TestModel = .{};
    var positions = quad.positions[0..4].*;
    for (&positions) |*position| for (position) |*value| {
        value.* = test_model.chooseFloat(smith, value.*);
    };
    var indices = quad.indices.?[0..6].*;
    for (&indices) |*index| if (smith.value(bool)) {
        index.* = smith.valueRangeAtMost(u32, 0, 5);
    };
    const nodes = try std.fmt.allocPrint(arena, "[{{\"children\":[1],\"scale\":[{s},{s},{s}]}},{{\"mesh\":0,\"scale\":[-1,1,1]}}]", .{
        try test_model.chooseNumber(arena, smith, "2"), try test_model.chooseNumber(arena, smith, "2"), try test_model.chooseNumber(arena, smith, "2"),
    });
    const built = try (test_model.TestModel{ .positions = &positions, .normals = null, .texcoords = null, .indices = &indices, .nodes = nodes }).build(arena);
    const bytes = try arena.dupe(u8, built.file);
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| {
        const at = smith.index(bytes.len);
        const len = @min(smith.valueRangeAtMost(u8, 1, 4), bytes.len - at);
        smith.bytes(bytes[at..][0..len]);
    }
    const edited = bytes[0 .. bytes.len - smith.valueRangeAtMost(u32, 0, @intCast(bytes.len))];
    const baked = bake(arena, edited, .none, "model") catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return,
    };
    try baked.layout.validate();
    try baked.layout.validateBuffer(baked.buffer);
}

test {
    _ = @import("tree.zig");
}
