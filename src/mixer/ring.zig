//! A queue between two threads, one pushing and one popping, that neither locks nor allocates once it
//! is made: what the app's thread hands the audio thread, and what comes back.

const std = @import("std");

/// A single-producer, single-consumer ring of `T`s: one thread pushes, one pops, each its own end.
/// Pushing publishes the value with a release store, so the consumer's acquire load sees it whole;
/// popping hands the slot back the same way. Its capacity is a power of two.
pub fn Ring(comptime T: type) type {
    return struct {
        const Self = @This();

        items: []T,
        /// The next slot the consumer reads, counted from the first ever: written by the consumer.
        head: std.atomic.Value(usize) align(std.atomic.cache_line) = .init(0),
        /// The next slot the producer writes, counted the same way: written by the producer.
        tail: std.atomic.Value(usize) align(std.atomic.cache_line) = .init(0),

        /// A ring of at least `capacity` items, rounded up to a power of two.
        pub fn init(allocator: std.mem.Allocator, capacity: usize) std.mem.Allocator.Error!Self {
            const items = try allocator.alloc(T, std.math.ceilPowerOfTwo(usize, @max(capacity, 1)) catch return error.OutOfMemory);
            return .{ .items = items };
        }

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            allocator.free(self.items);
        }

        /// How many items the producer may push before the ring is full. The producer's alone to ask.
        pub fn freeCount(self: *const Self) usize {
            const tail = self.tail.load(.monotonic);
            return self.items.len - (tail -% self.head.load(.acquire));
        }

        /// `item` at the producer's end, or `false`, nothing pushed, when the ring is full.
        pub fn push(self: *Self, item: T) bool {
            const tail = self.tail.load(.monotonic);
            if (tail -% self.head.load(.acquire) == self.items.len) return false;
            self.items[tail & (self.items.len - 1)] = item;
            self.tail.store(tail +% 1, .release);
            return true;
        }

        /// The item at the consumer's end, left in the ring, or `null` when it is empty: what the
        /// consumer looks at before it decides to take it. The consumer's alone to ask.
        pub fn peek(self: *const Self) ?*const T {
            const head = self.head.load(.monotonic);
            if (head == self.tail.load(.acquire)) return null;
            return &self.items[head & (self.items.len - 1)];
        }

        /// The item at the consumer's end, taken, or `null` when it is empty.
        pub fn pop(self: *Self) ?T {
            const item = (self.peek() orelse return null).*;
            self.head.store(self.head.load(.monotonic) +% 1, .release);
            return item;
        }
    };
}

test "items come out in the order they went in, across the end of the buffer" {
    var ring: Ring(u32) = try .init(std.testing.allocator, 4);
    defer ring.deinit(std.testing.allocator);

    // Ten rounds of three through four slots: the indices wrap twice over.
    var next_in: u32 = 0;
    var next_out: u32 = 0;
    for (0..10) |_| {
        for (0..3) |_| {
            try std.testing.expect(ring.push(next_in));
            next_in += 1;
        }
        for (0..3) |_| {
            try std.testing.expectEqual(next_out, ring.pop().?);
            next_out += 1;
        }
    }
    try std.testing.expectEqual(null, ring.pop());
}

test "a full ring refuses a push and keeps what it holds" {
    var ring: Ring(u32) = try .init(std.testing.allocator, 3);
    defer ring.deinit(std.testing.allocator);

    // Three rounds up to four.
    try std.testing.expectEqual(4, ring.freeCount());
    for (0..4) |i| try std.testing.expect(ring.push(@intCast(i)));
    try std.testing.expectEqual(0, ring.freeCount());
    try std.testing.expect(!ring.push(99));

    try std.testing.expectEqual(0, ring.peek().?.*);
    try std.testing.expectEqual(0, ring.pop().?);
    try std.testing.expectEqual(1, ring.freeCount());
    try std.testing.expect(ring.push(4));
    for (1..5) |i| try std.testing.expectEqual(@as(u32, @intCast(i)), ring.pop().?);
}

test "two threads pass every item through a small ring in order, none lost or seen twice" {
    var ring: Ring(u64) = try .init(std.testing.allocator, 8);
    defer ring.deinit(std.testing.allocator);
    const count = 200_000;

    const Producer = struct {
        fn run(target: *Ring(u64)) void {
            var next: u64 = 0;
            while (next < count) {
                if (target.push(next)) next += 1 else std.atomic.spinLoopHint();
            }
        }
    };
    const thread = try std.Thread.spawn(.{}, Producer.run, .{&ring});
    var expected: u64 = 0;
    while (expected < count) {
        if (ring.pop()) |item| {
            try std.testing.expectEqual(expected, item);
            expected += 1;
        } else std.atomic.spinLoopHint();
    }
    thread.join();
    try std.testing.expectEqual(null, ring.pop());
}
