//! Searching a collision mesh's tree of boxes, in the mesh's own frame: every triangle whose leaf's box
//! overlaps a box (`Overlaps`), and where a ray first meets a triangle (`castRay`). On a stack as deep as
//! the format allows a tree to be (`asset.CollisionMeshLayout.max_depth`), so a search allocates nothing.

const std = @import("std");
const math = @import("math");
const asset = @import("asset");

const Layout = asset.CollisionMeshLayout;
const Vec3f = math.Vec3f;

/// The mesh's corner `index`, as a vector.
pub fn corner(parts: Layout.Parts, index: u32) Vec3f {
    const position = parts.positions[index];
    return .{ .x = position[0], .y = position[1], .z = position[2] };
}

fn nodeBox(node: Layout.Node) math.AABB3f {
    return .{ .min = .{ .x = node.min[0], .y = node.min[1], .z = node.min[2] }, .max = .{ .x = node.max[0], .y = node.max[1], .z = node.max[2] } };
}

/// The triangles whose leaves' boxes overlap `box`, each once, in the tree's order — triangles a box
/// near them may touch, for the narrow phase to test.
pub const Overlaps = struct {
    parts: Layout.Parts,
    box: math.AABB3f,
    stack: [Layout.max_depth + 1]u32 = undefined,
    waiting: usize = 1,
    /// The leaf being handed out: its next triangle, and one past its last.
    next_triangle: u32 = 0,
    end_triangle: u32 = 0,

    pub fn init(parts: Layout.Parts, box: math.AABB3f) Overlaps {
        var overlaps: Overlaps = .{ .parts = parts, .box = box };
        overlaps.stack[0] = 0;
        return overlaps;
    }

    pub fn next(self: *Overlaps) ?u32 {
        while (true) {
            if (self.next_triangle < self.end_triangle) {
                defer self.next_triangle += 1;
                return self.next_triangle;
            }
            if (self.waiting == 0) return null;
            self.waiting -= 1;
            const at = self.stack[self.waiting];
            const node = self.parts.nodes[at];
            if (!nodeBox(node).overlaps(self.box)) continue;
            if (node.isLeaf()) {
                self.next_triangle = node.first;
                self.end_triangle = node.first + node.count;
            } else {
                self.stack[self.waiting] = node.first;
                self.stack[self.waiting + 1] = at + 1;
                self.waiting += 2;
            }
        }
    }
};

pub const RayHit = struct {
    /// Along the ray, in lengths of its direction.
    t: f32,
    triangle: u32,
};

/// Where `ray`, in the mesh's frame, first meets a triangle no farther than `max_t` along it, from
/// either side; of two at one `t`, the lower triangle.
pub fn castRay(parts: Layout.Parts, ray: math.Ray3f, max_t: f32) ?RayHit {
    var best: ?RayHit = null;
    var limit = max_t;
    var stack: [Layout.max_depth + 1]u32 = undefined;
    var waiting: usize = 1;
    stack[0] = 0;
    while (waiting > 0) {
        waiting -= 1;
        const at = stack[waiting];
        const node = parts.nodes[at];
        const entry = ray.intersectBox(nodeBox(node)) orelse continue;
        if (entry > limit) continue;
        if (node.isLeaf()) {
            for (node.first..node.first + node.count) |index| {
                const triangle = parts.triangles[index];
                const t = ray.intersectTriangle(corner(parts, triangle[0]), corner(parts, triangle[1]), corner(parts, triangle[2])) orelse continue;
                if (t > limit) continue;
                if (best == null or t < best.?.t or (t == best.?.t and index < best.?.triangle)) {
                    best = .{ .t = t, .triangle = @intCast(index) };
                    limit = t;
                }
            }
            continue;
        }
        // The nearer child searched first, so the farther is cut by what it found.
        const first_entry = ray.intersectBox(nodeBox(parts.nodes[at + 1])) orelse std.math.inf(f32);
        const second_entry = ray.intersectBox(nodeBox(parts.nodes[node.first])) orelse std.math.inf(f32);
        if (first_entry <= second_entry) {
            stack[waiting] = node.first;
            stack[waiting + 1] = at + 1;
        } else {
            stack[waiting] = at + 1;
            stack[waiting + 1] = node.first;
        }
        waiting += 2;
    }
    return best;
}

const testing = std.testing;
const fixtures = @import("../fixtures.zig");

fn randomSoup(arena: std.mem.Allocator, random: std.Random, count: usize) !struct { positions: [][3]f32, triangles: [][3]u32 } {
    const positions = try arena.alloc([3]f32, count * 3);
    const triangles = try arena.alloc([3]u32, count);
    for (triangles, 0..) |*triangle, at| {
        const center: [3]f32 = .{ (random.float(f32) - 0.5) * 20, (random.float(f32) - 0.5) * 20, (random.float(f32) - 0.5) * 20 };
        for (0..3) |c| positions[at * 3 + c] = .{ center[0] + random.float(f32) * 2 - 1, center[1] + random.float(f32) * 2 - 1, center[2] + random.float(f32) * 2 - 1 };
        triangle.* = .{ @intCast(at * 3), @intCast(at * 3 + 1), @intCast(at * 3 + 2) };
    }
    return .{ .positions = positions, .triangles = triangles };
}

test "a box's overlaps are every triangle whose box it overlaps, once each" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var prng: std.Random.DefaultPrng = .init(12);
    const random = prng.random();
    const soup = try randomSoup(arena.allocator(), random, 300);
    const parts = try fixtures.buildTree(arena.allocator(), soup.positions, soup.triangles, null);
    for (0..100) |_| {
        const low: Vec3f = .{ .x = (random.float(f32) - 0.5) * 20, .y = (random.float(f32) - 0.5) * 20, .z = (random.float(f32) - 0.5) * 20 };
        const box: math.AABB3f = .{ .min = low, .max = .{ .x = low.x + random.float(f32) * 5, .y = low.y + random.float(f32) * 5, .z = low.z + random.float(f32) * 5 } };
        var seen = try std.DynamicBitSet.initEmpty(arena.allocator(), soup.triangles.len);
        var overlaps: Overlaps = .init(parts, box);
        while (overlaps.next()) |index| {
            try testing.expect(!seen.isSet(index));
            seen.set(index);
            // Tight: only from a leaf whose box overlaps.
            for (parts.nodes) |node| if (node.isLeaf() and index >= node.first and index < node.first + node.count) {
                try testing.expect(nodeBox(node).overlaps(box));
            };
        }
        // Every triangle whose own box overlaps is among them: its leaf's box holds it.
        for (soup.triangles, 0..) |triangle, index| {
            var own: math.AABB3f = .empty;
            for (triangle) |c| own = own.extend(corner(parts, c));
            if (own.overlaps(box)) try testing.expect(seen.isSet(index));
        }
    }
}

test "a ray meets the nearest triangle it crosses, as looking at every one finds" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var prng: std.Random.DefaultPrng = .init(13);
    const random = prng.random();
    const soup = try randomSoup(arena.allocator(), random, 300);
    const parts = try fixtures.buildTree(arena.allocator(), soup.positions, soup.triangles, null);
    var hits: usize = 0;
    for (0..300) |_| {
        // Aimed at a triangle's middle, so most pass through the soup.
        const origin: Vec3f = .{ .x = (random.float(f32) - 0.5) * 30, .y = (random.float(f32) - 0.5) * 30, .z = (random.float(f32) - 0.5) * 30 };
        const aimed = soup.triangles[random.uintLessThan(usize, soup.triangles.len)];
        const target = math.Vector.mulScalar(math.Vector.add(math.Vector.add(corner(parts, aimed[0]), corner(parts, aimed[1])), corner(parts, aimed[2])), 1.0 / 3.0);
        const ray: math.Ray3f = .{ .origin = origin, .direction = math.Vector.mulScalar(math.Vector.sub(target, origin), 0.05) };
        var expected: ?RayHit = null;
        for (soup.triangles, 0..) |triangle, index| {
            const t = ray.intersectTriangle(corner(parts, triangle[0]), corner(parts, triangle[1]), corner(parts, triangle[2])) orelse continue;
            if (t > 40) continue;
            if (expected == null or t < expected.?.t) expected = .{ .t = t, .triangle = @intCast(index) };
        }
        const found = castRay(parts, ray, 40);
        try testing.expectEqual(expected, found);
        hits += @intFromBool(found != null);
    }
    try testing.expect(hits > 100);
}
