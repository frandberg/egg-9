//! What the 3D physics tests share: collision meshes made by hand, with a tree over them. Compiled into
//! tests alone.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const core = @import("core");

const Layout = asset.CollisionMeshLayout;

/// A tree over `triangles` built for a test: each node halves its run by index, which is all a search
/// needs to be checked against looking at every triangle. Every edge real unless `edges` says. In
/// `arena`; the triangles are not reordered.
pub fn buildTree(arena: std.mem.Allocator, positions: []const [3]f32, triangles: []const [3]u32, edges: ?[]const u8) !Layout.Parts {
    var nodes: std.ArrayList(Layout.Node) = .empty;
    const Builder = struct {
        fn split(allocator: std.mem.Allocator, list: *std.ArrayList(Layout.Node), points: []const [3]f32, all: []const [3]u32, first: u32, count: u32) !void {
            var box: math.AABB3f = .empty;
            for (all[first..][0..count]) |triangle| for (triangle) |index| {
                box = box.extend(.{ .x = points[index][0], .y = points[index][1], .z = points[index][2] });
            };
            const at = list.items.len;
            try list.append(allocator, .{ .min = .{ box.min.x, box.min.y, box.min.z }, .max = .{ box.max.x, box.max.y, box.max.z }, .first = first, .count = count });
            if (count <= 4) return;
            const half = count / 2;
            try split(allocator, list, points, all, first, half);
            list.items[at].first = @intCast(list.items.len);
            list.items[at].count = 0;
            try split(allocator, list, points, all, first + half, count - half);
        }
    };
    try Builder.split(arena, &nodes, positions, triangles, 0, @intCast(triangles.len));
    const all_real = try arena.alloc(u8, triangles.len);
    @memset(all_real, 0b111);
    return .{ .positions = positions, .triangles = triangles, .nodes = nodes.items, .edges = edges orelse all_real };
}

/// `parts` as a loaded collision mesh, its layout's counts and bounds theirs, in `arena`.
pub fn loaded(arena: std.mem.Allocator, parts: Layout.Parts) !core.Assets.CollisionMesh {
    const layout = try arena.create(Layout);
    layout.* = .{
        .buffer = "test.bin",
        .vertex_count = @intCast(parts.positions.len),
        .triangle_count = @intCast(parts.triangles.len),
        .node_count = @intCast(parts.nodes.len),
        .bounds = .{ .min = parts.nodes[0].min, .max = parts.nodes[0].max },
    };
    return .{ .parts = parts, .layout = layout };
}
