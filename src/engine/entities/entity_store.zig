const std = @import("std");

const log = std.log.scoped(.entity_store);

/// How a game refers to one of its live entities, including from a field of another live entity.
///
/// Live data only. Authored scene data refers to entities by `scene.EntityUuid`, and the scene
/// serializer rejects an `EntityHandle` at compile time — a handle is an index into one store in one
/// process, meaningless in a file.
///
/// Not generic over the entity type, so a live entity type can hold `?EntityHandle` fields without
/// defining itself in terms of itself.
pub const EntityHandle = struct {
    index: u32,
    generation: u32,

    pub fn eql(lhs: EntityHandle, rhs: EntityHandle) bool {
        return lhs.index == rhs.index and lhs.generation == rhs.generation;
    }
};

/// A container for a game's live entities, behind generational handles. Optional: an engine system a
/// game opts into by using it, like `BatchRenderer` — the `src/runtime/` module never sees it.
///
/// It knows nothing about uuids or scene files. A game that builds its live world from a
/// `scene.Scene` keeps its own uuid → handle map while doing so; see the "a live world is built from
/// a loaded scene" test in `scene/scene_test.zig` for the pattern.
///
/// The store manages slots and nothing else: it never looks inside an `Entity`, so a fat struct, a
/// `union(enum)` of kinds and anything in between are held the same way. A slot's `generation` counts
/// its reuses and a handle carries the generation it was issued at, so a handle to a destroyed entity
/// misses instead of reaching whichever entity took its slot. Iteration walks the slots and skips dead
/// ones, so it costs the high-water mark, not the live count.
pub fn EntityStore(comptime Entity: type) type {
    return struct {
        const Self = @This();

        const Slot = struct {
            generation: u32,
            alive: bool,
            entity: Entity,
        };

        allocator: std.mem.Allocator,
        slots: std.ArrayList(Slot) = .empty,
        /// Dead slots, reused last-freed first.
        free: std.ArrayList(u32) = .empty,
        live: u32 = 0,

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.slots.deinit(self.allocator);
            self.free.deinit(self.allocator);
        }

        /// Add an entity. `undefined` is fine when the caller fills it in afterwards — that is how a
        /// slot is reserved so other entities can be given a handle to it first.
        pub fn create(self: *Self, entity: Entity) !EntityHandle {
            if (self.free.items.len == 0) try self.slots.ensureUnusedCapacity(self.allocator, 1);

            const index: u32 = if (self.free.pop()) |reused| reused else blk: {
                const appended: u32 = @intCast(self.slots.items.len);
                self.slots.appendAssumeCapacity(.{ .generation = 0, .alive = false, .entity = undefined });
                break :blk appended;
            };

            const slot = &self.slots.items[index];
            slot.alive = true;
            slot.entity = entity;
            self.live += 1;
            return .{ .index = index, .generation = slot.generation };
        }

        /// Remove an entity. Every handle to it misses from now on, including after its slot is
        /// reused. A stale or unknown handle is logged and ignored — this is what cleanup paths call.
        pub fn destroy(self: *Self, handle: EntityHandle) void {
            const slot = self.liveSlot(handle) orelse {
                log.err("destroy of a stale or unknown entity handle {}:{}", .{ handle.index, handle.generation });
                return;
            };
            // Reserved against the bound rather than by one: a slot is on the free list at most once,
            // so the list never holds more entries than there are slots.
            self.free.ensureTotalCapacity(self.allocator, self.slots.items.len) catch {
                log.err("out of memory recording a freed entity slot; the slot is leaked, not reused", .{});
                self.retire(slot);
                return;
            };
            self.retire(slot);
            self.free.appendAssumeCapacity(handle.index);
        }

        /// Destroy every entity, keeping capacity — unloading a level. Every outstanding handle goes
        /// stale.
        pub fn clear(self: *Self) void {
            for (self.slots.items, 0..) |*slot, index| {
                if (!slot.alive) continue;
                self.retire(slot);
                self.free.ensureTotalCapacity(self.allocator, self.slots.items.len) catch continue;
                self.free.appendAssumeCapacity(@intCast(index));
            }
        }

        pub fn get(self: *Self, handle: EntityHandle) ?*Entity {
            const slot = self.liveSlot(handle) orelse return null;
            return &slot.entity;
        }

        pub fn count(self: *const Self) u32 {
            return self.live;
        }

        pub const Entry = struct {
            handle: EntityHandle,
            entity: *Entity,
        };

        pub const ConstEntry = struct {
            handle: EntityHandle,
            entity: *const Entity,
        };

        /// Live entities in slot order. Destroying the current entity mid-iteration is fine; creating
        /// one may reallocate the slots under the iterator, so don't.
        pub fn iterator(self: *Self) Iterator {
            return .{ .store = self };
        }

        pub fn constIterator(self: *const Self) ConstIterator {
            return .{ .store = self };
        }

        pub const Iterator = struct {
            store: *Self,
            index: u32 = 0,

            pub fn next(it: *Iterator) ?Entry {
                while (it.index < it.store.slots.items.len) {
                    const index = it.index;
                    it.index += 1;
                    const slot = &it.store.slots.items[index];
                    if (!slot.alive) continue;
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .entity = &slot.entity };
                }
                return null;
            }
        };

        pub const ConstIterator = struct {
            store: *const Self,
            index: u32 = 0,

            pub fn next(it: *ConstIterator) ?ConstEntry {
                while (it.index < it.store.slots.items.len) {
                    const index = it.index;
                    it.index += 1;
                    const slot = &it.store.slots.items[index];
                    if (!slot.alive) continue;
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .entity = &slot.entity };
                }
                return null;
            }
        };

        fn liveSlot(self: *Self, handle: EntityHandle) ?*Slot {
            if (handle.index >= self.slots.items.len) return null;
            const slot = &self.slots.items[handle.index];
            if (!slot.alive or slot.generation != handle.generation) return null;
            return slot;
        }

        fn retire(self: *Self, slot: *Slot) void {
            slot.alive = false;
            slot.generation +%= 1;
            slot.entity = undefined;
            self.live -= 1;
        }
    };
}

test "a handle reaches its entity until it is destroyed" {
    var store = EntityStore(u32).init(std.testing.allocator);
    defer store.deinit();

    const a = try store.create(10);
    const b = try store.create(20);
    try std.testing.expectEqual(@as(u32, 2), store.count());
    try std.testing.expectEqual(@as(u32, 10), store.get(a).?.*);
    try std.testing.expectEqual(@as(u32, 20), store.get(b).?.*);

    store.destroy(a);
    try std.testing.expectEqual(null, store.get(a));
    try std.testing.expectEqual(@as(u32, 1), store.count());
    try std.testing.expectEqual(@as(u32, 20), store.get(b).?.*);
}

test "a stale handle misses after its slot is reused" {
    var store = EntityStore(u32).init(std.testing.allocator);
    defer store.deinit();

    const old = try store.create(1);
    store.destroy(old);
    const new = try store.create(2);

    // Same slot, a different generation: the reuse is what this is about, so check it happened.
    try std.testing.expectEqual(old.index, new.index);
    try std.testing.expect(old.generation != new.generation);
    try std.testing.expectEqual(null, store.get(old));
    try std.testing.expectEqual(@as(u32, 2), store.get(new).?.*);
}

test "iteration visits live entities only" {
    var store = EntityStore(u32).init(std.testing.allocator);
    defer store.deinit();

    _ = try store.create(1);
    const doomed = try store.create(2);
    _ = try store.create(3);
    store.destroy(doomed);

    var sum: u32 = 0;
    var visited: u32 = 0;
    var it = store.iterator();
    while (it.next()) |entry| {
        sum += entry.entity.*;
        visited += 1;
    }
    try std.testing.expectEqual(@as(u32, 2), visited);
    try std.testing.expectEqual(@as(u32, 4), sum);
}

test "clear makes every handle stale and keeps the store usable" {
    var store = EntityStore(u32).init(std.testing.allocator);
    defer store.deinit();

    const a = try store.create(1);
    _ = try store.create(2);
    store.clear();
    try std.testing.expectEqual(@as(u32, 0), store.count());
    try std.testing.expectEqual(null, store.get(a));

    const again = try store.create(3);
    try std.testing.expectEqual(@as(u32, 3), store.get(again).?.*);
    try std.testing.expectEqual(null, store.get(a));
}
