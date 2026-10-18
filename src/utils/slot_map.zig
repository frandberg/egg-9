//! Generational slot maps: values behind handles that miss once their value is gone, instead of
//! reaching whatever took its slot.
//!
//! **One container where there were three.** An app's live entities (`EntityStore`), the physics
//! world's bodies and the Vulkan backend's staged writes each had one, the second built on the first
//! with conversions back and forth so its handles could be a type of their own, the third written out
//! again by hand. A tag makes a distinct handle type without a second container: `SlotHandle(.body)`
//! and `SlotHandle(.entity)` cannot be passed for one another, which is all the second copy bought.

const std = @import("std");

const log = std.log.scoped(.slot_map);

/// How a `SlotMap(tag, …)`'s values are referred to: a slot, and the generation of it the handle was
/// issued for.
///
/// Generic over the tag only, never the value type, so a type can hold handles to its own kind — a live
/// entity a `?SlotHandle(.entity)` field — without defining itself in terms of itself.
pub fn SlotHandle(comptime tag: @EnumLiteral()) type {
    return struct {
        index: u32,
        generation: u32,

        /// Means something only to the map in this process that issued it, so a scene refuses to hold
        /// one, with this as the reason (`engine.scene`'s serializer reads the declaration).
        pub const live_only = "a handle into one process's SlotMap(." ++ @tagName(tag) ++ ", …); authored data refers to " ++
            "entities by EntityUuid and to assets by asset handle; in-play state belongs in the game's live entity type";

        pub fn eql(lhs: @This(), rhs: @This()) bool {
            return lhs.index == rhs.index and lhs.generation == rhs.generation;
        }

        pub fn format(self: @This(), writer: *std.Io.Writer) !void {
            try writer.print("{s}: {}/{}", .{ @tagName(tag), self.index, self.generation });
        }
    };
}

/// Values of type `T` behind `SlotHandle(tag)`s.
///
/// The map manages slots and nothing else: it never looks inside a value, so a fat struct and a
/// `union(enum)` are held alike. A slot's generation counts its reuses, starting at 0, and a handle
/// carries the generation it was issued at, so a handle to a removed value misses. The slot freed last
/// is reused first. Iteration is in slot order and skips free slots, so it costs the high-water mark,
/// not the live count.
///
/// Free slots are threaded through themselves rather than kept in a second list, so removing never
/// allocates and so never fails: `EntityStore` kept a list, and its `destroy` had an out-of-memory path
/// that leaked the slot.
pub fn SlotMap(comptime tag: @EnumLiteral(), comptime T: type) type {
    return struct {
        const Self = @This();

        pub const Handle = SlotHandle(tag);

        const none = std.math.maxInt(u32);

        const Slot = struct {
            generation: u32,
            alive: bool,
            /// While the slot is free, the next free one after it.
            next_free: u32,
            value: T,
        };

        allocator: std.mem.Allocator,
        slots: std.ArrayList(Slot) = .empty,
        /// The free slots, as a list threaded through them: the one freed last first.
        first_free: u32 = none,
        live: u32 = 0,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.slots.deinit(self.allocator);
        }

        /// Add a value. `undefined` is fine when the caller fills it in afterwards — that is how a slot
        /// is reserved so other values can be given a handle to it first.
        pub fn create(self: *Self, value: T) !Handle {
            const index: u32 = if (self.first_free != none) blk: {
                const reused = self.first_free;
                self.first_free = self.slots.items[reused].next_free;
                break :blk reused;
            } else blk: {
                const appended: u32 = @intCast(self.slots.items.len);
                try self.slots.append(self.allocator, .{ .generation = 0, .alive = false, .next_free = none, .value = undefined });
                break :blk appended;
            };
            const slot = &self.slots.items[index];
            slot.alive = true;
            slot.value = value;
            self.live += 1;
            return .{ .index = index, .generation = slot.generation };
        }

        /// Remove a value. Every handle to it misses from now on, including after its slot is reused.
        /// A stale or unknown handle is logged and ignored — this is what cleanup paths call.
        pub fn destroy(self: *Self, handle: Handle) void {
            _ = self.take(handle) catch |err| {
                log.err("destroy of {s} handle {}/{}: {s}", .{ @tagName(tag), handle.index, handle.generation, @errorName(err) });
            };
        }

        /// Remove a value and hand it back. The handle is stale afterwards, as after `destroy`.
        pub fn take(self: *Self, handle: Handle) error{ InvalidHandle, StaleHandle }!T {
            const value = (try self.validate(handle)).*;
            self.retire(handle.index);
            return value;
        }

        /// Remove every value, keeping capacity — unloading a level. Every outstanding handle goes
        /// stale.
        pub fn clear(self: *Self) void {
            for (self.slots.items, 0..) |slot, index| {
                if (slot.alive) self.retire(@intCast(index));
            }
        }

        /// The value a handle names, or `null` if it is gone or never was.
        pub fn get(self: *const Self, handle: Handle) ?*T {
            return self.validate(handle) catch null;
        }

        /// The value a handle names, or why not: `StaleHandle` for one whose value was removed, which
        /// is a use after free in the caller; `InvalidHandle` for one this map never issued.
        pub fn validate(self: *const Self, handle: Handle) error{ InvalidHandle, StaleHandle }!*T {
            if (handle.index >= self.slots.items.len) return error.InvalidHandle;
            const slot = &self.slots.items[handle.index];
            if (slot.generation != handle.generation) return error.StaleHandle;
            // A free slot still at the handle's generation: a handle made up rather than issued.
            if (!slot.alive) return error.InvalidHandle;
            return &slot.value;
        }

        pub fn count(self: *const Self) u32 {
            return self.live;
        }

        pub const Entry = struct {
            handle: Handle,
            value: *T,
        };

        pub const ConstEntry = struct {
            handle: Handle,
            value: *const T,
        };

        /// Live values in slot order. Destroying the current value mid-iteration is fine; creating one
        /// may reallocate the slots under the iterator, so don't.
        pub fn iterator(self: *Self) Iterator {
            return .{ .map = self };
        }

        pub fn constIterator(self: *const Self) ConstIterator {
            return .{ .map = self };
        }

        pub const Iterator = struct {
            map: *Self,
            index: u32 = 0,

            pub fn next(it: *Iterator) ?Entry {
                while (it.index < it.map.slots.items.len) {
                    const index = it.index;
                    it.index += 1;
                    const slot = &it.map.slots.items[index];
                    if (!slot.alive) continue;
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .value = &slot.value };
                }
                return null;
            }
        };

        pub const ConstIterator = struct {
            map: *const Self,
            index: u32 = 0,

            pub fn next(it: *ConstIterator) ?ConstEntry {
                while (it.index < it.map.slots.items.len) {
                    const index = it.index;
                    it.index += 1;
                    const slot = &it.map.slots.items[index];
                    if (!slot.alive) continue;
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .value = &slot.value };
                }
                return null;
            }
        };

        fn retire(self: *Self, index: u32) void {
            const slot = &self.slots.items[index];
            slot.alive = false;
            slot.generation +%= 1;
            slot.value = undefined;
            slot.next_free = self.first_free;
            self.first_free = index;
            self.live -= 1;
        }
    };
}

test "a handle reaches its value until it is destroyed" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    const a = try map.create(10);
    const b = try map.create(20);
    try std.testing.expectEqual(@as(u32, 2), map.count());
    try std.testing.expectEqual(@as(u32, 10), map.get(a).?.*);
    try std.testing.expectEqual(@as(u32, 20), map.get(b).?.*);

    map.destroy(a);
    try std.testing.expectEqual(null, map.get(a));
    try std.testing.expectEqual(@as(u32, 1), map.count());
    try std.testing.expectEqual(@as(u32, 20), map.get(b).?.*);
}

test "a stale handle misses after its slot is reused" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    const old = try map.create(1);
    map.destroy(old);
    const new = try map.create(2);

    // Same slot, a different generation: the reuse is what this is about, so check it happened.
    try std.testing.expectEqual(old.index, new.index);
    try std.testing.expect(old.generation != new.generation);
    try std.testing.expectEqual(null, map.get(old));
    try std.testing.expectEqual(@as(u32, 2), map.get(new).?.*);
}

test "iteration visits live values only" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    _ = try map.create(1);
    const doomed = try map.create(2);
    _ = try map.create(3);
    map.destroy(doomed);

    var sum: u32 = 0;
    var visited: u32 = 0;
    var it = map.iterator();
    while (it.next()) |entry| {
        sum += entry.value.*;
        visited += 1;
    }
    try std.testing.expectEqual(@as(u32, 2), visited);
    try std.testing.expectEqual(@as(u32, 4), sum);
}

test "clear makes every handle stale and keeps the map usable" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    const a = try map.create(1);
    _ = try map.create(2);
    map.clear();
    try std.testing.expectEqual(@as(u32, 0), map.count());
    try std.testing.expectEqual(null, map.get(a));

    const again = try map.create(3);
    try std.testing.expectEqual(@as(u32, 3), map.get(again).?.*);
    try std.testing.expectEqual(null, map.get(a));
}

test "take hands the value back and leaves the handle stale" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    const handle = try map.create(7);
    try std.testing.expectEqual(@as(u32, 7), try map.take(handle));
    try std.testing.expectEqual(@as(u32, 0), map.count());
    try std.testing.expectError(error.StaleHandle, map.take(handle));
    // Still stale once the slot holds something else.
    _ = try map.create(8);
    try std.testing.expectError(error.StaleHandle, map.validate(handle));
}

test "validate tells a handle never issued from one whose value is gone" {
    var map = SlotMap(.test_value, u32).init(std.testing.allocator);
    defer map.deinit();

    const handle = try map.create(1);
    try std.testing.expectError(error.InvalidHandle, map.validate(.{ .index = 5, .generation = 0 }));
    try std.testing.expectError(error.StaleHandle, map.validate(.{ .index = handle.index, .generation = handle.generation + 1 }));
    _ = try map.take(handle);
    // The freed slot is at generation 1 now: a handle claiming it is a made-up one, not a stale one.
    try std.testing.expectError(error.InvalidHandle, map.validate(.{ .index = handle.index, .generation = 1 }));
    try std.testing.expectError(error.StaleHandle, map.validate(handle));
}
