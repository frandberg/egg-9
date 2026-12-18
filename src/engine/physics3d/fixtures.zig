//! What the 3D physics tests build their simulations from: bodies by shape and kind in a simulation of
//! `u32` users, a floor, steps at 60 Hz, and collision meshes made by hand, with a tree over them.
//! Compiled into tests alone.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");
const core = @import("core");
const simulation_file = @import("simulation.zig");
const Kind = @import("../physics_parts/kind.zig").Kind;

const Layout = asset.CollisionMeshLayout;
const Vec3f = math.Vec3f;

pub const TestSimulation = simulation_file.Simulation(u32);

/// The step every test takes: 60 Hz.
pub const dt: f32 = 1.0 / 60.0;

/// A box body `size` across at `position`, unturned, its user 0.
pub fn box(position: Vec3f, size: Vec3f, kind: Kind) TestSimulation.Body {
    return .{ .collider = .{ .shape = .{ .box = .{ .size = size } } }, .position = position, .kind = kind, .user = 0 };
}

/// A ball body of `radius` at `position`, its user 0.
pub fn ball(position: Vec3f, radius: f32, kind: Kind) TestSimulation.Body {
    return .{ .collider = .{ .shape = .{ .sphere = .{ .radius = radius } } }, .position = position, .kind = kind, .user = 0 };
}

/// `body` carrying `user`: what comes back with its contacts and hits.
pub fn withUser(body: TestSimulation.Body, user: u32) TestSimulation.Body {
    var owned = body;
    owned.user = user;
    return owned;
}

/// A static floor 40 meters square, its top at y = 0.
pub fn addFloor(simulation: *TestSimulation) !simulation_file.BodyHandle {
    return simulation.add(box(.{ .x = 0, .y = -0.5, .z = 0 }, .{ .x = 40, .y = 1, .z = 40 }, .static));
}

/// `steps` steps of `dt`.
pub fn stepFor(simulation: *TestSimulation, steps: usize) !void {
    for (0..steps) |_| _ = try simulation.step(dt);
}

/// A tree over `triangles` built for a test: each node halves its run by index, which is all a search
/// needs to be checked against looking at every triangle. Every edge real unless `edges` says. In
/// `arena`; the triangles are not reordered.
pub fn buildTree(arena: std.mem.Allocator, positions: []const [3]f32, triangles: []const [3]u32, edges: ?[]const u8) !Layout.Parts {
    var nodes: std.ArrayList(Layout.Node) = .empty;
    const Builder = struct {
        fn split(allocator: std.mem.Allocator, list: *std.ArrayList(Layout.Node), points: []const [3]f32, all: []const [3]u32, first: u32, count: u32) !void {
            var bounds: math.AABB3f = .empty;
            for (all[first..][0..count]) |triangle| for (triangle) |index| {
                bounds = bounds.extend(.{ .x = points[index][0], .y = points[index][1], .z = points[index][2] });
            };
            const at = list.items.len;
            try list.append(allocator, .{ .min = .{ bounds.min.x, bounds.min.y, bounds.min.z }, .max = .{ bounds.max.x, bounds.max.y, bounds.max.z }, .first = first, .count = count });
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
