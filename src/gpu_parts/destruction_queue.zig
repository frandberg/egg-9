//! Resources destroyed while the GPU may still use them, each released once every submission that
//! could name it has finished: a value on a graphics queue's timeline and one on a transfer queue's,
//! as every backend submits (`src/vulkan/CLAUDE.md` and `src/metal/CLAUDE.md`, destroying resources).

const std = @import("std");

/// The submissions a destroyed resource waits for: a value on the graphics queue's timeline and one
/// on the transfer queue's. `graphics` is `null` while the frame being recorded may name it, until
/// that frame is submitted or canceled (`resolveFrame`).
pub const Retire = struct {
    graphics: ?u64,
    transfer: u64,

    fn hasPassed(self: Retire, completed: Completed) bool {
        const graphics = self.graphics orelse return false;
        return completed.graphics >= graphics and completed.transfer >= self.transfer;
    }
};

/// What each queue's timeline has reached.
pub const Completed = struct {
    graphics: u64,
    transfer: u64,
};

/// What a creation that found its global table full may wait for the destroyed resources holding
/// (`DestructionQueue.findNewestSubmitted`): the texture table's elements or the sampler table's.
pub const Holding = enum { texture_elements, sampler_elements };

/// Destroyed `Resource`s, oldest first, each with the submissions it waits for.
pub fn DestructionQueue(comptime Resource: type) type {
    return struct {
        /// In the order they were destroyed, which is the order of their `Retire`s: each names the
        /// newest submissions when it was destroyed, so the entries that have passed are a prefix.
        entries: std.ArrayList(Entry) = .empty,

        const Self = @This();

        pub const Entry = struct {
            resource: Resource,
            retire: Retire,
        };

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.entries.deinit(allocator);
        }

        /// Room for `live` more entries than are queued, so a destroy of any of `live` resources
        /// alive never allocates: `push` cannot fail, and a destroy never has to choose between
        /// leaking a resource and destroying it under a frame.
        pub fn reserve(self: *Self, allocator: std.mem.Allocator, live: usize) std.mem.Allocator.Error!void {
            try self.entries.ensureTotalCapacity(allocator, self.entries.items.len + live);
        }

        /// Queue `resource` until `retire` has passed. Needs the room `reserve` made for it.
        pub fn push(self: *Self, resource: Resource, retire: Retire) void {
            self.entries.appendAssumeCapacity(.{ .resource = resource, .retire = retire });
        }

        /// The frame that was being recorded was submitted as `graphics`, or canceled — then
        /// `graphics` is the last value submitted before it, since nothing it recorded runs.
        pub fn resolveFrame(self: *Self, graphics: u64) void {
            // What waits for the frame was destroyed while it recorded, so it is the newest.
            var index = self.entries.items.len;
            while (index > 0) {
                index -= 1;
                const retire = &self.entries.items[index].retire;
                if (retire.graphics != null) break;
                retire.graphics = graphics;
            }
        }

        /// How many of the oldest entries no submission can still name.
        pub fn countPassed(self: *const Self, completed: Completed) usize {
            for (self.entries.items, 0..) |entry, index| {
                if (!entry.retire.hasPassed(completed)) return index;
            }
            return self.entries.items.len;
        }

        /// Forget the oldest `count` entries, once their resources are destroyed.
        pub fn dropOldest(self: *Self, count: usize) void {
            self.entries.replaceRangeAssumeCapacity(0, count, &.{});
        }

        /// The newest submissions an entry `matches` waits for, among those whose frame was
        /// submitted: what to wait for to release every such entry. `null` when there is none.
        pub fn findNewestSubmitted(self: *const Self, matches: *const fn (*const Resource) bool) ?Retire {
            var index = self.entries.items.len;
            while (index > 0) {
                index -= 1;
                const entry = &self.entries.items[index];
                if (entry.retire.graphics != null and matches(&entry.resource)) return entry.retire;
            }
            return null;
        }
    };
}

const TestQueue = DestructionQueue(u32);

fn pushAll(queue: *TestQueue, entries: []const TestQueue.Entry) !void {
    try queue.reserve(std.testing.allocator, entries.len);
    for (entries) |entry| queue.push(entry.resource, entry.retire);
}

test "an entry is released once both queues have passed what it waits for" {
    var queue: TestQueue = .{};
    defer queue.deinit(std.testing.allocator);
    try pushAll(&queue, &.{.{ .resource = 1, .retire = .{ .graphics = 5, .transfer = 2 } }});

    try std.testing.expectEqual(0, queue.countPassed(.{ .graphics = 4, .transfer = 9 }));
    try std.testing.expectEqual(0, queue.countPassed(.{ .graphics = 9, .transfer = 1 }));
    try std.testing.expectEqual(1, queue.countPassed(.{ .graphics = 5, .transfer = 2 }));
}

test "the oldest are released first, and one still waiting holds back those after it" {
    var queue: TestQueue = .{};
    defer queue.deinit(std.testing.allocator);
    try pushAll(&queue, &.{
        .{ .resource = 1, .retire = .{ .graphics = 1, .transfer = 0 } },
        .{ .resource = 2, .retire = .{ .graphics = 3, .transfer = 0 } },
        .{ .resource = 3, .retire = .{ .graphics = 2, .transfer = 0 } },
    });

    try std.testing.expectEqual(1, queue.countPassed(.{ .graphics = 2, .transfer = 0 }));
    queue.dropOldest(1);
    try std.testing.expectEqual(2, queue.entries.items[0].resource);
    try std.testing.expectEqual(2, queue.countPassed(.{ .graphics = 3, .transfer = 0 }));
}

test "what a recording frame may name waits for that frame's submission, and for nothing once it is canceled" {
    var queue: TestQueue = .{};
    defer queue.deinit(std.testing.allocator);
    try pushAll(&queue, &.{
        .{ .resource = 1, .retire = .{ .graphics = 4, .transfer = 0 } },
        .{ .resource = 2, .retire = .{ .graphics = null, .transfer = 0 } },
        .{ .resource = 3, .retire = .{ .graphics = null, .transfer = 0 } },
    });

    // However far the timeline has come, the frame has not been submitted.
    try std.testing.expectEqual(1, queue.countPassed(.{ .graphics = 1000, .transfer = 0 }));
    queue.resolveFrame(5);
    try std.testing.expectEqual(1, queue.countPassed(.{ .graphics = 4, .transfer = 0 }));
    try std.testing.expectEqual(3, queue.countPassed(.{ .graphics = 5, .transfer = 0 }));
    // Resolved once: the next frame's resolution leaves them alone.
    queue.resolveFrame(9);
    try std.testing.expectEqual(5, queue.entries.items[2].retire.graphics);

    // Canceled: the frame's entries wait for what was submitted before it.
    try pushAll(&queue, &.{.{ .resource = 4, .retire = .{ .graphics = null, .transfer = 0 } }});
    queue.resolveFrame(5);
    try std.testing.expectEqual(4, queue.countPassed(.{ .graphics = 5, .transfer = 0 }));
}

test "the newest submitted entry that matches is what a wait releases every match by" {
    var queue: TestQueue = .{};
    defer queue.deinit(std.testing.allocator);
    const isEven = struct {
        fn isEven(resource: *const u32) bool {
            return resource.* % 2 == 0;
        }
    }.isEven;
    try std.testing.expectEqual(null, queue.findNewestSubmitted(&isEven));

    try pushAll(&queue, &.{
        .{ .resource = 2, .retire = .{ .graphics = 1, .transfer = 7 } },
        .{ .resource = 4, .retire = .{ .graphics = 3, .transfer = 8 } },
        .{ .resource = 5, .retire = .{ .graphics = 4, .transfer = 8 } },
        .{ .resource = 6, .retire = .{ .graphics = null, .transfer = 9 } },
    });
    try std.testing.expectEqual(Retire{ .graphics = 3, .transfer = 8 }, queue.findNewestSubmitted(&isEven).?);
}
