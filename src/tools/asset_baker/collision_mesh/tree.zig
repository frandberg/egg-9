//! A tree of boxes over a collision mesh's triangles, laid out as `asset.CollisionMeshLayout` says:
//! depth first, each inner node's first child after it, each leaf a run of the triangles in the order
//! they are put in.
//!
//! **Split by the surface area heuristic, binned**: of sixteen planes on each axis across the triangles'
//! centers, the one whose two sides' boxes, weighted by how many triangles each holds, have the least
//! area — what a search through the tree pays to visit them. **Halved by the centers where that would
//! leave the tree too deep** for a search's stack (`max_depth`): halving reaches leaves of `max_leaf`
//! in as few levels as can be, so a node is halved only once the levels left are what halving needs.
//! Every choice breaks ties by order, so the same triangles make the same tree.

const std = @import("std");
const asset = @import("asset");

const Node = asset.CollisionMeshLayout.Node;
const max_depth = asset.CollisionMeshLayout.max_depth;

/// The most triangles a leaf holds.
pub const max_leaf = 4;
const bin_count = 16;

pub const Tree = struct {
    /// The triangles, by index into what was built from, in the order the leaves are met.
    order: []const u32,
    /// Depth first, node 0 the root.
    nodes: []const Node,
};

/// The tree over `triangles`, each three indices into `positions`; at least one triangle. In `arena`.
pub fn build(arena: std.mem.Allocator, positions: []const [3]f32, triangles: []const [3]u32) std.mem.Allocator.Error!Tree {
    std.debug.assert(triangles.len > 0);
    const boxes = try arena.alloc(Box, triangles.len);
    const centers = try arena.alloc([3]f32, triangles.len);
    for (triangles, boxes, centers) |triangle, *box, *center| {
        box.* = .empty;
        for (triangle) |corner| box.* = box.extend(positions[corner]);
        for (center, box.min, box.max) |*value, low, high| value.* = low / 2 + high / 2;
    }
    const order = try arena.alloc(u32, triangles.len);
    for (order, 0..) |*triangle, at| triangle.* = @intCast(at);
    var building: Building = .{ .arena = arena, .boxes = boxes, .centers = centers, .order = order, .scratch = try arena.alloc(u32, triangles.len) };
    _ = try building.split(0, @intCast(triangles.len), 1);
    return .{ .order = order, .nodes = building.nodes.items };
}

const Box = struct {
    min: [3]f32,
    max: [3]f32,

    const empty: Box = .{ .min = @splat(std.math.inf(f32)), .max = @splat(-std.math.inf(f32)) };

    fn extend(self: Box, point: [3]f32) Box {
        var grown = self;
        for (0..3) |axis| {
            grown.min[axis] = @min(grown.min[axis], point[axis]);
            grown.max[axis] = @max(grown.max[axis], point[axis]);
        }
        return grown;
    }

    /// The box round both. Merging `empty` changes nothing.
    fn merge(self: Box, other: Box) Box {
        var merged = self;
        for (0..3) |axis| {
            merged.min[axis] = @min(self.min[axis], other.min[axis]);
            merged.max[axis] = @max(self.max[axis], other.max[axis]);
        }
        return merged;
    }

    /// Half the area of its faces — all a comparison of areas needs — in `f64`, which holds the
    /// product of any two `f32` extents.
    fn halfArea(self: Box) f64 {
        const x: f64 = self.max[0] - self.min[0];
        const y: f64 = self.max[1] - self.min[1];
        const z: f64 = self.max[2] - self.min[2];
        return x * y + y * z + z * x;
    }
};

const Building = struct {
    arena: std.mem.Allocator,
    boxes: []const Box,
    centers: []const [3]f32,
    /// The triangles, reordered in place as the tree splits them.
    order: []u32,
    /// Room to partition a run into.
    scratch: []u32,
    nodes: std.ArrayList(Node) = .empty,

    /// The node over `order[first..][0..count]`, `depth` deep, and the nodes under it after it; its index.
    fn split(self: *Building, first: u32, count: u32, depth: u32) std.mem.Allocator.Error!u32 {
        const at: u32 = @intCast(self.nodes.items.len);
        const run = self.order[first..][0..count];
        var box: Box = .empty;
        for (run) |triangle| box = box.merge(self.boxes[triangle]);
        try self.nodes.append(self.arena, .{ .min = box.min, .max = box.max, .first = first, .count = count });
        if (count <= max_leaf) return at;

        const half = if (countLevels(count) >= max_depth - depth) null else self.findPlane(run);
        const left_count = if (half) |plane| self.partition(run, plane) else self.halve(run);
        _ = try self.split(first, left_count, depth + 1);
        const right = try self.split(first + left_count, count - left_count, depth + 1);
        self.nodes.items[at].first = right;
        self.nodes.items[at].count = 0;
        return at;
    }

    const Plane = struct { axis: usize, bin: usize, low: f32, extent: f32 };

    /// The binned plane whose sides cost least, or `null` when every center is at one place on each axis
    /// or no plane leaves triangles on both sides.
    fn findPlane(self: *const Building, run: []const u32) ?Plane {
        var best: ?Plane = null;
        var best_cost = std.math.inf(f64);
        for (0..3) |axis| {
            var low = std.math.inf(f32);
            var high = -std.math.inf(f32);
            for (run) |triangle| {
                low = @min(low, self.centers[triangle][axis]);
                high = @max(high, self.centers[triangle][axis]);
            }
            const extent = high - low;
            if (!(extent > 0) or !std.math.isFinite(extent)) continue;
            var counts: [bin_count]u32 = @splat(0);
            var boxes: [bin_count]Box = @splat(.empty);
            for (run) |triangle| {
                const bin = findBin(self.centers[triangle][axis], low, extent);
                counts[bin] += 1;
                boxes[bin] = boxes[bin].merge(self.boxes[triangle]);
            }
            // Each plane's right side swept from the far end, then its left from the near one.
            var right_areas: [bin_count]f64 = undefined;
            var right_counts: [bin_count]u32 = undefined;
            var sweep: Box = .empty;
            var swept: u32 = 0;
            var bin: usize = bin_count;
            while (bin > 1) {
                bin -= 1;
                sweep = sweep.merge(boxes[bin]);
                swept += counts[bin];
                right_areas[bin] = sweep.halfArea();
                right_counts[bin] = swept;
            }
            sweep = .empty;
            swept = 0;
            for (1..bin_count) |plane| {
                sweep = sweep.merge(boxes[plane - 1]);
                swept += counts[plane - 1];
                if (swept == 0 or right_counts[plane] == 0) continue;
                const cost = sweep.halfArea() * @as(f64, @floatFromInt(swept)) + right_areas[plane] * @as(f64, @floatFromInt(right_counts[plane]));
                if (cost < best_cost) {
                    best_cost = cost;
                    best = .{ .axis = axis, .bin = plane, .low = low, .extent = extent };
                }
            }
        }
        return best;
    }

    /// `run` put in order, its triangles left of `plane` first, each side in the order it was: how many
    /// are left of it.
    fn partition(self: *Building, run: []u32, plane: Plane) u32 {
        const scratch = self.scratch[0..run.len];
        var left: usize = 0;
        for (run) |triangle| {
            if (findBin(self.centers[triangle][plane.axis], plane.low, plane.extent) < plane.bin) {
                scratch[left] = triangle;
                left += 1;
            }
        }
        var right = left;
        for (run) |triangle| {
            if (findBin(self.centers[triangle][plane.axis], plane.low, plane.extent) >= plane.bin) {
                scratch[right] = triangle;
                right += 1;
            }
        }
        @memcpy(run, scratch);
        return @intCast(left);
    }

    /// `run` sorted by its centers along the axis they spread furthest on, then by index, and cut in
    /// half: how many are in the first half.
    fn halve(self: *Building, run: []u32) u32 {
        var spread: [3]f32 = undefined;
        for (0..3) |axis| {
            var low = std.math.inf(f32);
            var high = -std.math.inf(f32);
            for (run) |triangle| {
                low = @min(low, self.centers[triangle][axis]);
                high = @max(high, self.centers[triangle][axis]);
            }
            spread[axis] = high - low;
        }
        var axis: usize = 0;
        for (1..3) |candidate| if (spread[candidate] > spread[axis]) {
            axis = candidate;
        };
        const Order = struct {
            centers: []const [3]f32,
            axis: usize,
            fn lessThan(context: @This(), a: u32, b: u32) bool {
                const ca = context.centers[a][context.axis];
                const cb = context.centers[b][context.axis];
                return ca < cb or (ca == cb and a < b);
            }
        };
        std.sort.pdq(u32, run, Order{ .centers = self.centers, .axis = axis }, Order.lessThan);
        return @intCast(run.len / 2);
    }
};

/// Which of the bins across `low` to `low + extent` `value` falls in.
fn findBin(value: f32, low: f32, extent: f32) usize {
    const scaled = (value - low) / extent * bin_count;
    if (!(scaled > 0)) return 0;
    return @min(@as(usize, @intFromFloat(scaled)), bin_count - 1);
}

/// How many levels halving takes `count` triangles to leaves of `max_leaf`.
fn countLevels(count: u32) u32 {
    var levels: u32 = 0;
    var reach: u64 = max_leaf;
    while (reach < count) : (reach *= 2) levels += 1;
    return levels;
}

test "halving reaches leaves in as few levels as can be" {
    try std.testing.expectEqual(@as(u32, 0), countLevels(4));
    try std.testing.expectEqual(@as(u32, 1), countLevels(5));
    try std.testing.expectEqual(@as(u32, 1), countLevels(8));
    try std.testing.expectEqual(@as(u32, 2), countLevels(9));
    try std.testing.expectEqual(@as(u32, 30), countLevels(std.math.maxInt(u32)));
}

test "a node deep in the tree is halved once the levels left are only what halving needs" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 64 small triangles, each half again as far along x as the one before: the heuristic cuts the far
    // ones off a few at a time, deeper than halving. Started 60 deep, four levels are left — exactly what
    // halving 64 into leaves of four takes — so it must halve all the way down.
    const count = 64;
    const positions = try a.alloc([3]f32, count * 3);
    const triangles = try a.alloc([3]u32, count);
    for (triangles, 0..) |*triangle, at| {
        const x = std.math.pow(f32, 1.5, @floatFromInt(at));
        positions[at * 3] = .{ x, 0, 0 };
        positions[at * 3 + 1] = .{ x + 0.1, 0, 0 };
        positions[at * 3 + 2] = .{ x, 0.1, 0 };
        triangle.* = .{ @intCast(at * 3), @intCast(at * 3 + 1), @intCast(at * 3 + 2) };
    }
    const tree = try build(a, positions, triangles);
    var deepest: u32 = 0;
    measureDepth(tree.nodes, 0, 1, &deepest);
    // Built from the root, the heuristic is free to go deeper than halving's five levels.
    try std.testing.expect(deepest > 5);

    const boxes = try a.alloc(Box, count);
    const centers = try a.alloc([3]f32, count);
    for (triangles, boxes, centers) |triangle, *box, *center| {
        box.* = .empty;
        for (triangle) |corner| box.* = box.extend(positions[corner]);
        for (center, box.min, box.max) |*value, low, high| value.* = low / 2 + high / 2;
    }
    const order = try a.alloc(u32, count);
    for (order, 0..) |*triangle, at| triangle.* = @intCast(at);
    var building: Building = .{ .arena = a, .boxes = boxes, .centers = centers, .order = order, .scratch = try a.alloc(u32, count) };
    _ = try building.split(0, count, max_depth - 4);
    deepest = 0;
    measureDepth(building.nodes.items, 0, max_depth - 4, &deepest);
    try std.testing.expectEqual(@as(u32, max_depth), deepest);
}

/// The depth of the deepest leaf under `at`, at `depth`, into `deepest`: what a test of a tree's shape
/// checks.
pub fn measureDepth(nodes: []const Node, at: u32, depth: u32, deepest: *u32) void {
    deepest.* = @max(deepest.*, depth);
    if (nodes[at].isLeaf()) return;
    measureDepth(nodes, at + 1, depth + 1, deepest);
    measureDepth(nodes, nodes[at].first, depth + 1, deepest);
}
