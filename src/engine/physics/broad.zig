//! Broad phase: which pairs of bounds overlap, by sort-and-sweep on x.

const std = @import("std");
const math = @import("math");

/// Two entries of the bounds slice whose boxes overlap. `a < b` always.
pub const Pair = struct {
    a: u32,
    b: u32,

    fn lessThan(_: void, lhs: Pair, rhs: Pair) bool {
        return lhs.a < rhs.a or (lhs.a == rhs.a and lhs.b < rhs.b);
    }
};

/// Every pair of `bounds` that overlap, sorted by `(a, b)`. `order` is scratch, kept by the caller so
/// its capacity survives between calls.
///
/// **Sort-and-sweep, not a spatial hash or a tree.** Sorting by `min.x` and sweeping forward until a
/// box starts past the current one's `max.x` finds every x-overlap in `O(n log n + k)`, and needs no
/// tuning: a hash needs a cell size that is wrong for any world mixing large and small bodies, and a
/// tree earns its upkeep through incremental updates this does not have — everything is rebuilt per
/// query. It degrades when many bodies share an x-range (a tall column), which is when a second axis
/// or a tree becomes worth it.
///
/// **Deterministic by construction.** The sort is stable, so equal `min.x` keep index order, and the
/// output is sorted by index pair rather than sweep order — so the same bodies give the same pairs in
/// the same order however they are arranged in space.
///
/// Inclusive on touching edges, like `AABB2.overlaps`: the broad phase must never drop a pair the
/// narrow phase would accept, and the narrow phase makes the strict call.
pub fn findPairs(
    allocator: std.mem.Allocator,
    bounds: []const math.AABB2f,
    order: *std.ArrayList(u32),
    pairs: *std.ArrayList(Pair),
) !void {
    pairs.clearRetainingCapacity();
    order.clearRetainingCapacity();
    try order.ensureTotalCapacity(allocator, bounds.len);
    for (0..bounds.len) |index| order.appendAssumeCapacity(@intCast(index));
    std.mem.sort(u32, order.items, bounds, byMinX);

    for (order.items, 0..) |first, position| {
        const box = bounds[first];
        for (order.items[position + 1 ..]) |second| {
            const other = bounds[second];
            // Sorted by min.x, so once one starts past this box's right edge, all the rest do too.
            if (other.min.x > box.max.x) break;
            if (other.min.y > box.max.y or other.max.y < box.min.y) continue;
            try pairs.append(allocator, .{ .a = @min(first, second), .b = @max(first, second) });
        }
    }
    std.mem.sort(Pair, pairs.items, {}, Pair.lessThan);
}

fn byMinX(bounds: []const math.AABB2f, lhs: u32, rhs: u32) bool {
    return bounds[lhs].min.x < bounds[rhs].min.x;
}

fn aabb(min_x: f32, min_y: f32, max_x: f32, max_y: f32) math.AABB2f {
    return .{ .min = .{ .x = min_x, .y = min_y }, .max = .{ .x = max_x, .y = max_y } };
}

test "only boxes overlapping on both axes pair up" {
    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(std.testing.allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(std.testing.allocator);

    const bounds = [_]math.AABB2f{
        aabb(0, 0, 2, 2),
        aabb(1, 5, 3, 6), // overlaps 0 on x only
        aabb(1, 1, 3, 3), // overlaps 0 on both
        aabb(2, 2, 4, 4), // touches 0's corner, overlaps 2
    };
    try findPairs(std.testing.allocator, &bounds, &order, &pairs);
    try std.testing.expectEqualSlices(Pair, &.{
        .{ .a = 0, .b = 2 },
        .{ .a = 0, .b = 3 },
        .{ .a = 2, .b = 3 },
    }, pairs.items);
}

test "the sweep finds exactly the pairs a brute-force check does" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();

    var bounds: [200]math.AABB2f = undefined;
    for (&bounds) |*box| {
        const x = random.float(f32) * 20;
        const y = random.float(f32) * 20;
        box.* = aabb(x, y, x + random.float(f32) * 2, y + random.float(f32) * 2);
    }

    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(std.testing.allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(std.testing.allocator);
    try findPairs(std.testing.allocator, &bounds, &order, &pairs);

    var expected: std.ArrayList(Pair) = .empty;
    defer expected.deinit(std.testing.allocator);
    for (0..bounds.len) |a| for (a + 1..bounds.len) |b| {
        if (bounds[a].overlaps(bounds[b])) try expected.append(std.testing.allocator, .{ .a = @intCast(a), .b = @intCast(b) });
    };
    // A random set dense enough that this is a real comparison, not two empty lists agreeing.
    try std.testing.expect(expected.items.len > 50);
    try std.testing.expectEqualSlices(Pair, expected.items, pairs.items);
}
