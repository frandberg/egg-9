const std = @import("std");
const scene = @import("scene.zig");

const EntityHandle = scene.EntityHandle;
const EntityUuid = scene.EntityUuid;
const log = std.log.scoped(.entity_store);

/// A game's entities, laid out however the game laid out `Entity`, behind generational handles.
///
/// The store manages slots and identity and nothing else: it never looks inside an `Entity`, so a
/// fat struct, a `union(enum)` of kinds and anything in between are held the same way. Systems that
/// want a different layout of some of that data — a renderer's draw list, a physics broadphase —
/// build their own from the entities, rather than this store trying to be one layout for all of them.
///
/// One slot per entity, reused after a destroy. A slot's `generation` counts its reuses, and a handle
/// carries the generation it was issued at, so a handle to a destroyed entity misses instead of
/// reaching whichever entity took its slot. Iteration walks the slots and skips dead ones, so it
/// costs the high-water mark, not the live count — the right trade for scenes, which grow far more
/// than they churn.
pub fn EntityStore(comptime Entity: type) type {
    return struct {
        const Self = @This();

        const Slot = struct {
            generation: u32,
            alive: bool,
            uuid: EntityUuid,
            entity: Entity,
        };

        allocator: std.mem.Allocator,
        /// Mints uuids for `create`. Passed in rather than owned so a test can make them
        /// deterministic, and so the store has no opinion about where randomness comes from.
        random: std.Random,
        slots: std.ArrayList(Slot) = .empty,
        /// Dead slots, reused last-freed first.
        free: std.ArrayList(u32) = .empty,
        by_uuid: std.AutoHashMapUnmanaged(EntityUuid, u32) = .empty,
        live: u32 = 0,

        pub fn init(allocator: std.mem.Allocator, random: std.Random) Self {
            return .{ .allocator = allocator, .random = random };
        }

        pub fn deinit(self: *Self) void {
            self.slots.deinit(self.allocator);
            self.free.deinit(self.allocator);
            self.by_uuid.deinit(self.allocator);
        }

        /// Add an entity with a fresh uuid.
        pub fn create(self: *Self, entity: Entity) !EntityHandle {
            return self.createWithUuid(EntityUuid.generate(self.random), entity);
        }

        /// Add an entity with an identity it already has — loading a scene, or an editor restoring a
        /// deleted entity under its old id.
        pub fn createWithUuid(self: *Self, uuid: EntityUuid, entity: Entity) !EntityHandle {
            if (self.by_uuid.contains(uuid)) return error.DuplicateEntityUuid;

            // Everything that can fail, before anything is recorded.
            try self.by_uuid.ensureUnusedCapacity(self.allocator, 1);
            if (self.free.items.len == 0) try self.slots.ensureUnusedCapacity(self.allocator, 1);

            const index: u32 = if (self.free.pop()) |reused| reused else blk: {
                const appended: u32 = @intCast(self.slots.items.len);
                self.slots.appendAssumeCapacity(.{ .generation = 0, .alive = false, .uuid = uuid, .entity = undefined });
                break :blk appended;
            };

            const slot = &self.slots.items[index];
            slot.alive = true;
            slot.uuid = uuid;
            slot.entity = entity;
            self.by_uuid.putAssumeCapacity(uuid, index);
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
            // Cannot fail: a slot can only be on the free list once, and the list never holds more
            // entries than there are slots — so reserve against that bound instead.
            self.free.ensureTotalCapacity(self.allocator, self.slots.items.len) catch {
                log.err("out of memory recording a freed entity slot; the slot is leaked, not reused", .{});
                self.retire(slot);
                return;
            };
            self.retire(slot);
            self.free.appendAssumeCapacity(handle.index);
        }

        /// Destroy every entity, keeping capacity. Every outstanding handle goes stale.
        pub fn clear(self: *Self) void {
            for (self.slots.items, 0..) |*slot, index| {
                if (!slot.alive) continue;
                self.retire(slot);
                // `destroy`'s reservation, made once for the whole sweep.
                self.free.ensureTotalCapacity(self.allocator, self.slots.items.len) catch continue;
                self.free.appendAssumeCapacity(@intCast(index));
            }
        }

        pub fn get(self: *Self, handle: EntityHandle) ?*Entity {
            const slot = self.liveSlot(handle) orelse return null;
            return &slot.entity;
        }

        pub fn uuidOf(self: *const Self, handle: EntityHandle) ?EntityUuid {
            if (handle.index >= self.slots.items.len) return null;
            const slot = &self.slots.items[handle.index];
            if (!slot.alive or slot.generation != handle.generation) return null;
            return slot.uuid;
        }

        pub fn handleOf(self: *const Self, uuid: EntityUuid) ?EntityHandle {
            const index = self.by_uuid.get(uuid) orelse return null;
            return .{ .index = index, .generation = self.slots.items[index].generation };
        }

        pub fn count(self: *const Self) u32 {
            return self.live;
        }

        pub const Entry = struct {
            handle: EntityHandle,
            uuid: EntityUuid,
            entity: *Entity,
        };

        pub const ConstEntry = struct {
            handle: EntityHandle,
            uuid: EntityUuid,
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
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .uuid = slot.uuid, .entity = &slot.entity };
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
                    return .{ .handle = .{ .index = index, .generation = slot.generation }, .uuid = slot.uuid, .entity = &slot.entity };
                }
                return null;
            }
        };

        /// What `serialize` translates entity references through. The seam a container other than this
        /// store plugs into: anything with these two functions can be saved and loaded.
        pub fn references(self: *const Self) References {
            return .{ .store = self };
        }

        pub const References = struct {
            store: *const Self,

            pub fn toUuid(refs: References, handle: EntityHandle) ?EntityUuid {
                return refs.store.uuidOf(handle);
            }

            pub fn toHandle(refs: References, uuid: EntityUuid) ?EntityHandle {
                return refs.store.handleOf(uuid);
            }
        };

        fn liveSlot(self: *Self, handle: EntityHandle) ?*Slot {
            if (handle.index >= self.slots.items.len) return null;
            const slot = &self.slots.items[handle.index];
            if (!slot.alive or slot.generation != handle.generation) return null;
            return slot;
        }

        fn retire(self: *Self, slot: *Slot) void {
            _ = self.by_uuid.remove(slot.uuid);
            slot.alive = false;
            slot.generation +%= 1;
            slot.entity = undefined;
            self.live -= 1;
        }
    };
}

test "a handle reaches its entity until it is destroyed" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = EntityStore(u32).init(std.testing.allocator, prng.random());
    defer store.deinit();

    const a = try store.create(10);
    const b = try store.create(20);
    try std.testing.expectEqual(@as(u32, 2), store.count());
    try std.testing.expectEqual(@as(u32, 10), store.get(a).?.*);
    try std.testing.expectEqual(@as(u32, 20), store.get(b).?.*);

    store.destroy(a);
    try std.testing.expectEqual(null, store.get(a));
    try std.testing.expectEqual(null, store.uuidOf(a));
    try std.testing.expectEqual(@as(u32, 1), store.count());
    try std.testing.expectEqual(@as(u32, 20), store.get(b).?.*);
}

test "a stale handle misses after its slot is reused" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = EntityStore(u32).init(std.testing.allocator, prng.random());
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

test "uuid and handle translate both ways, and only for live entities" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = EntityStore(u32).init(std.testing.allocator, prng.random());
    defer store.deinit();

    const uuid = try EntityUuid.parse("00000000-0000-4000-8000-0000000000aa");
    const handle = try store.createWithUuid(uuid, 7);
    try std.testing.expect(store.uuidOf(handle).?.eql(uuid));
    try std.testing.expect(store.handleOf(uuid).?.eql(handle));
    try std.testing.expectError(error.DuplicateEntityUuid, store.createWithUuid(uuid, 8));

    store.destroy(handle);
    try std.testing.expectEqual(null, store.handleOf(uuid));
}

test "iteration visits live entities only" {
    var prng = std.Random.DefaultPrng.init(1);
    var store = EntityStore(u32).init(std.testing.allocator, prng.random());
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
    var prng = std.Random.DefaultPrng.init(1);
    var store = EntityStore(u32).init(std.testing.allocator, prng.random());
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
