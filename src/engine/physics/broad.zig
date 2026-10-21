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

/// Sort-and-sweep over the bodies' bounds on x, carrying the sort order from one call to the next
/// (`src/engine/CLAUDE.md`, the broad phase).
///
/// - The order is **kept between calls** and repaired with an insertion sort, near-linear on the
///   nearly sorted order bodies that barely move leave. It gives up after `16 × n` element moves and
///   does a full sort, so a frame where everything teleports costs a sort, not a quadratic.
/// - Keys and slots sort **together, contiguously**, so the sort never chases an index into `bounds`
///   per comparison. The sweep reads `bounds` through each entry's slot, which is the faster layout:
///   copying the bounds into sorted order first is slower. Measure before changing it.
/// - Pairs come out ordered by **counting sort on `a`** plus an insertion pass over the tiny per-`a`
///   runs, not a comparison sort.
///
/// **The carried order is only a hint, so it can never be wrong.** It is a permutation of the slots
/// `0..n-1`, and every key is recomputed from the current `bounds` before sorting, so whatever bodies
/// the slots now hold — after moves, or after a remove and an add that shifted every index — the sort
/// still produces the true order. A stale hint costs insertion moves, never a wrong pair, and needs
/// no invalidation on add or remove. The one requirement is that the permutation covers exactly
/// `0..n-1`, which holds while the count is unchanged; a different count rebuilds it.
///
/// **Deterministic.** Pairs are emitted sorted by `(a, b)` slot, whatever the sweep order — the same
/// bodies give the same pairs in the same order however they are arranged in space, and whether the
/// order was carried or rebuilt.
///
/// Inclusive on touching edges, like `AABB2.overlaps`: the broad phase never drops a pair the narrow
/// phase would accept, and the narrow phase makes the strict call.
pub const SweepAndPrune = struct {
    /// Slots sorted by `min.x`, with the key beside each so the sort compares contiguous memory.
    entries: std.ArrayList(Entry) = .empty,
    /// Pairs in sweep order, before the counting sort.
    raw: std.ArrayList(Pair) = .empty,
    counts: std.ArrayList(u32) = .empty,

    const Entry = struct { key: f32, slot: u32 };

    pub fn deinit(self: *SweepAndPrune, allocator: std.mem.Allocator) void {
        self.entries.deinit(allocator);
        self.raw.deinit(allocator);
        self.counts.deinit(allocator);
    }

    /// Every pair of `bounds` that overlap, sorted by `(a, b)`.
    pub fn findPairs(self: *SweepAndPrune, allocator: std.mem.Allocator, bounds: []const math.AABB2f, pairs: *std.ArrayList(Pair)) !void {
        const n = bounds.len;
        if (self.entries.items.len != n) {
            try self.entries.resize(allocator, n);
            for (self.entries.items, 0..) |*entry, slot| entry.* = .{ .key = bounds[slot].min.x, .slot = @intCast(slot) };
            std.mem.sortUnstable(Entry, self.entries.items, {}, byKey);
        } else {
            for (self.entries.items) |*entry| entry.key = bounds[entry.slot].min.x;
            if (!insertionSort(self.entries.items, 16 * n)) {
                std.mem.sortUnstable(Entry, self.entries.items, {}, byKey);
            }
        }

        self.raw.clearRetainingCapacity();
        const entries = self.entries.items;
        for (entries, 0..) |entry_p, p| {
            const box = bounds[entry_p.slot];
            for (entries[p + 1 ..]) |entry_q| {
                const other = bounds[entry_q.slot];
                if (other.min.x > box.max.x) break;
                if (other.min.y > box.max.y or other.max.y < box.min.y) continue;
                try self.raw.append(allocator, .{ .a = @min(entry_p.slot, entry_q.slot), .b = @max(entry_p.slot, entry_q.slot) });
            }
        }
        // Counting sort on `a`: a bucket per slot, filled in sweep order...
        try self.counts.resize(allocator, n + 1);
        @memset(self.counts.items, 0);
        for (self.raw.items) |pair| self.counts.items[pair.a + 1] += 1;
        for (1..n + 1) |slot| self.counts.items[slot] += self.counts.items[slot - 1];
        try pairs.resize(allocator, self.raw.items.len);
        for (self.raw.items) |pair| {
            pairs.items[self.counts.items[pair.a]] = pair;
            self.counts.items[pair.a] += 1;
        }
        // ...then each bucket ordered by `b`. Buckets hold a body's few neighbours, so an insertion
        // pass over the whole list costs about one comparison per pair and needs no fallback.
        insertionSortPairs(pairs.items);
    }

    fn byKey(_: void, lhs: Entry, rhs: Entry) bool {
        return lhs.key < rhs.key;
    }
};

/// Stable insertion sort by key, giving up after `budget` element moves. Returns whether it finished;
/// the caller falls back to a full sort if not. Near-linear when the input is nearly sorted.
fn insertionSort(entries: []SweepAndPrune.Entry, budget: usize) bool {
    if (entries.len < 2) return true;
    var moves: usize = 0;
    for (1..entries.len) |i| {
        const entry = entries[i];
        var j = i;
        while (j > 0 and entries[j - 1].key > entry.key) : (j -= 1) {
            entries[j] = entries[j - 1];
            moves += 1;
            if (moves > budget) {
                // Put the element being moved back before giving up: the slot it shifted from now
                // holds a duplicate, and leaving it would lose a body from the order entirely.
                entries[j - 1] = entry;
                return false;
            }
        }
        entries[j] = entry;
    }
    return true;
}

fn insertionSortPairs(pairs: []Pair) void {
    if (pairs.len < 2) return;
    for (1..pairs.len) |i| {
        const pair = pairs[i];
        var j = i;
        while (j > 0 and Pair.lessThan({}, pair, pairs[j - 1])) : (j -= 1) pairs[j] = pairs[j - 1];
        pairs[j] = pair;
    }
}

fn aabb(min_x: f32, min_y: f32, max_x: f32, max_y: f32) math.AABB2f {
    return .{ .min = .{ .x = min_x, .y = min_y }, .max = .{ .x = max_x, .y = max_y } };
}

test "only boxes overlapping on both axes pair up" {
    var sweep: SweepAndPrune = .{};
    defer sweep.deinit(std.testing.allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(std.testing.allocator);

    const bounds = [_]math.AABB2f{
        aabb(0, 0, 2, 2),
        aabb(1, 5, 3, 6), // overlaps 0 on x only
        aabb(1, 1, 3, 3), // overlaps 0 on both
        aabb(2, 2, 4, 4), // touches 0's corner, overlaps 2
    };
    try sweep.findPairs(std.testing.allocator, &bounds, &pairs);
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

    var sweep: SweepAndPrune = .{};
    defer sweep.deinit(std.testing.allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(std.testing.allocator);
    try sweep.findPairs(std.testing.allocator, &bounds, &pairs);

    var expected: std.ArrayList(Pair) = .empty;
    defer expected.deinit(std.testing.allocator);
    for (0..bounds.len) |a| for (a + 1..bounds.len) |b| {
        if (bounds[a].overlaps(bounds[b])) try expected.append(std.testing.allocator, .{ .a = @intCast(a), .b = @intCast(b) });
    };
    // A random set dense enough that this is a real comparison, not two empty lists agreeing.
    try std.testing.expect(expected.items.len > 50);
    try std.testing.expectEqualSlices(Pair, expected.items, pairs.items);
}

fn bruteForce(allocator: std.mem.Allocator, bounds: []const math.AABB2f, out: *std.ArrayList(Pair)) !void {
    out.clearRetainingCapacity();
    for (0..bounds.len) |a| for (a + 1..bounds.len) |b| {
        if (bounds[a].overlaps(bounds[b])) try out.append(allocator, .{ .a = @intCast(a), .b = @intCast(b) });
    };
}

test "a carried order gives the same pairs as a fresh sort, frame after frame" {
    // Bodies drift a little each frame, as in a running app, so the carried order goes slightly out
    // of date every time and the insertion sort repairs it. Every frame must match brute force.
    const allocator = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc04e);
    const random = prng.random();
    var bounds: [300]math.AABB2f = undefined;
    var velocity: [bounds.len][2]f32 = undefined;
    for (&bounds, &velocity) |*box, *v| {
        const x = random.float(f32) * 20;
        const y = random.float(f32) * 20;
        box.* = aabb(x, y, x + 0.2 + random.float(f32), y + 0.2 + random.float(f32));
        v.* = .{ (random.float(f32) - 0.5) * 0.3, (random.float(f32) - 0.5) * 0.3 };
    }
    var carried: SweepAndPrune = .{};
    defer carried.deinit(allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(allocator);
    var expected: std.ArrayList(Pair) = .empty;
    defer expected.deinit(allocator);

    var total: usize = 0;
    for (0..60) |_| {
        for (&bounds, velocity) |*box, v| {
            box.min.x += v[0];
            box.max.x += v[0];
            box.min.y += v[1];
            box.max.y += v[1];
        }
        try carried.findPairs(allocator, &bounds, &pairs);
        try bruteForce(allocator, &bounds, &expected);
        try std.testing.expectEqualSlices(Pair, expected.items, pairs.items);
        total += pairs.items.len;
    }
    try std.testing.expect(total > 1000);
}

test "a frame where everything teleports still finds every pair" {
    // Far past the insertion sort's budget: fails if giving up leaves the order half-repaired or loses
    // the element being moved.
    const allocator = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7e1e);
    const random = prng.random();
    var bounds: [500]math.AABB2f = undefined;
    for (&bounds) |*box| {
        const x = random.float(f32) * 30;
        const y = random.float(f32) * 30;
        box.* = aabb(x, y, x + 1, y + 1);
    }
    var carried: SweepAndPrune = .{};
    defer carried.deinit(allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(allocator);
    try carried.findPairs(allocator, &bounds, &pairs);
    // Reverse the x layout entirely: the carried order is now exactly backwards.
    for (&bounds) |*box| {
        const width = box.max.x - box.min.x;
        box.min.x = 30 - box.max.x;
        box.max.x = box.min.x + width;
    }
    try carried.findPairs(allocator, &bounds, &pairs);
    var expected: std.ArrayList(Pair) = .empty;
    defer expected.deinit(allocator);
    try bruteForce(allocator, &bounds, &expected);
    try std.testing.expectEqualSlices(Pair, expected.items, pairs.items);
}

test "an empty world and a single body find no pairs" {
    const allocator = std.testing.allocator;
    var sweep: SweepAndPrune = .{};
    defer sweep.deinit(allocator);
    var pairs: std.ArrayList(Pair) = .empty;
    defer pairs.deinit(allocator);
    try sweep.findPairs(allocator, &.{}, &pairs);
    try std.testing.expectEqual(@as(usize, 0), pairs.items.len);
    // Carried with one body, and then with none: both insertion passes see a slice too short to loop.
    try sweep.findPairs(allocator, &.{aabb(0, 0, 1, 1)}, &pairs);
    try sweep.findPairs(allocator, &.{aabb(0, 0, 1, 1)}, &pairs);
    try std.testing.expectEqual(@as(usize, 0), pairs.items.len);
}
