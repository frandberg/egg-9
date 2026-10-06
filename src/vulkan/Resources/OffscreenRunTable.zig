const std = @import("std");
const engine_core = @import("core");

const Gfx = engine_core.Graphics;

/// Where each offscreen target's run of table elements lives, per shader-data set and binding.
///
/// An offscreen target is one image *per frame in flight*, so putting one into a bindless binding
/// consumes `frames` consecutive elements rather than one. This is the bookkeeping for that: which
/// run a target was given, how far the high-water mark has advanced in each binding, and which runs
/// destroyed targets handed back.
///
/// **Device-free, deliberately.** It holds no Vulkan handle and makes no device call, which is what
/// lets the two rules that actually matter be tested without a GPU: that a run's elements track the
/// frame depth, and that reclaiming a run and reserving again returns the *same* base rather than
/// climbing. Both were previously only checkable by hand against a running sandbox.
///
/// **Reserve/commit, not take-then-fix-up.** `reserve` mutates nothing and pays for every slot
/// `commit` and a later release will need, so neither can fail. The shape exists because the caller
/// has a descriptor write to do in between, and that write can fail: the earlier version took a
/// recycled run off the free list before the write and advanced the cursor only after recording the
/// placement, so a failure part-way through leaked the run — and a failure to advance the cursor
/// handed the *next* target the same base, two targets aliasing one run.
///
/// The maps are `ArrayHashMap` rather than `HashMap` so a release can walk indices downward and
/// `swapRemoveAt`, which is one infallible pass. The previous code could not mutate a `HashMap`
/// mid-iteration and so restarted the walk from the top for every entry it removed — the same
/// quadratic shape that got the per-frame descriptor-set walk deleted.
pub fn OffscreenRunTable(comptime frames: u32) type {
    return struct {
        placements: PlacementMap = .empty,
        /// Where the next *fresh* run may start, per binding. Runs below it that nothing holds are on
        /// `free_runs`.
        next_slot: NextSlotMap = .empty,
        /// Runs handed back by destroyed targets, reused before `next_slot` advances. Without this a
        /// window resize leaks a run per recreation and eventually exhausts the binding.
        ///
        /// A flat list rather than a list per binding: there is one entry per live target per set, so
        /// a scan costs nothing, and a single `ensureUnusedCapacity` in `reserve` is what makes
        /// releasing infallible.
        free_runs: std.ArrayListUnmanaged(FreeRun) = .empty,

        const Self = @This();

        const PlacementKey = struct {
            set: Gfx.ShaderData.SetHandle,
            target: Gfx.OffscreenTarget.Handle,
        };

        /// The binding travels with the base because giving a run back needs to know whose space it
        /// came from.
        pub const Placement = struct {
            base: u32,
            binding: u32,
        };

        const BindingKey = struct {
            set: Gfx.ShaderData.SetHandle,
            binding: u32,
        };

        const FreeRun = struct {
            key: BindingKey,
            base: u32,
        };

        const PlacementMap = std.AutoArrayHashMapUnmanaged(PlacementKey, Placement);
        const NextSlotMap = std.AutoArrayHashMapUnmanaged(BindingKey, u32);

        /// What `reserve` decided. `.present` means this target already has a run in this binding, so
        /// there is nothing to write and nothing to commit — which is what makes
        /// `writeOffscreenTarget` idempotent.
        pub const Reservation = union(enum) {
            present,
            reserved: Reserved,

            pub const Reserved = struct {
                key: BindingKey,
                placement_key: PlacementKey,
                placement: Placement,
                /// Index in `free_runs` this run came from, or null for fresh ground.
                free_index: ?usize,
            };
        };

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            self.placements.deinit(allocator);
            self.next_slot.deinit(allocator);
            self.free_runs.deinit(allocator);
        }

        /// Pick a run for `target` in `(set, binding)` and reserve every slot `commit` will need.
        ///
        /// Nothing observable changes, so abandoning a reservation costs nothing and there is no
        /// `cancel` to forget. `capacity` is the binding's element count.
        pub fn reserve(
            self: *Self,
            allocator: std.mem.Allocator,
            set: Gfx.ShaderData.SetHandle,
            binding: u32,
            target: Gfx.OffscreenTarget.Handle,
            capacity: u32,
        ) !Reservation {
            const placement_key = PlacementKey{ .set = set, .target = target };
            if (self.placements.contains(placement_key)) return .present;

            const key = BindingKey{ .set = set, .binding = binding };

            // A run handed back by a destroyed target first; only then fresh ground.
            var free_index: ?usize = null;
            var base: u32 = self.next_slot.get(key) orelse 0;
            for (self.free_runs.items, 0..) |free_run, i| {
                if (std.meta.eql(free_run.key, key)) {
                    free_index = i;
                    base = free_run.base;
                    break;
                }
            }

            if (base + frames > capacity) return error.OffscreenTableFull;

            // Paid for here so that neither `commit` nor the eventual `releaseTarget` can fail. The
            // free-list slot is for giving *this* run back later, which is why a recycled run — which
            // already occupies one — does not need another.
            try self.placements.ensureUnusedCapacity(allocator, 1);
            try self.next_slot.ensureUnusedCapacity(allocator, 1);
            if (free_index == null) try self.free_runs.ensureUnusedCapacity(allocator, 1);

            return .{ .reserved = .{
                .key = key,
                .placement_key = placement_key,
                .placement = .{ .base = base, .binding = binding },
                .free_index = free_index,
            } };
        }

        /// Record a reservation. Cannot fail — `reserve` bought the capacity.
        pub fn commit(self: *Self, reservation: Reservation) void {
            const reserved = switch (reservation) {
                .present => return,
                .reserved => |reserved| reserved,
            };

            if (reserved.free_index) |index| {
                _ = self.free_runs.swapRemove(index);
            } else {
                self.next_slot.putAssumeCapacity(reserved.key, reserved.placement.base + frames);
            }
            self.placements.putAssumeCapacity(reserved.placement_key, reserved.placement);
        }

        /// The run `target` was given in `set`, if it has one.
        pub fn find(
            self: *const Self,
            set: Gfx.ShaderData.SetHandle,
            target: Gfx.OffscreenTarget.Handle,
        ) ?Placement {
            return self.placements.get(.{ .set = set, .target = target });
        }

        /// Hand back every run `target` holds, in every set, for reuse.
        ///
        /// Called when the target is destroyed. `SceneTarget.resize` destroys and recreates its
        /// target, so without this each resize leaks a run and a handful of them exhaust the binding.
        pub fn releaseTarget(self: *Self, target: Gfx.OffscreenTarget.Handle) void {
            var index = self.placements.count();
            while (index > 0) {
                index -= 1;
                const key = self.placements.keys()[index];
                if (!key.target.eql(target)) continue;

                const placement = self.placements.values()[index];
                self.placements.swapRemoveAt(index);
                self.free_runs.appendAssumeCapacity(.{
                    .key = .{ .set = key.set, .binding = placement.binding },
                    .base = placement.base,
                });
            }
        }

        /// Forget everything recorded against `set`, without recycling: the set is gone, so its table
        /// space goes with it.
        ///
        /// Called when a set or its pool is destroyed. Without it the table keeps entries keyed by a
        /// freed set handle for the rest of the process — and `FullscreenPass.deinit` destroys its
        /// pool with a live placement every single run.
        pub fn releaseSet(self: *Self, set: Gfx.ShaderData.SetHandle) void {
            var index = self.placements.count();
            while (index > 0) {
                index -= 1;
                if (self.placements.keys()[index].set.eql(set)) self.placements.swapRemoveAt(index);
            }

            var slot_index = self.next_slot.count();
            while (slot_index > 0) {
                slot_index -= 1;
                if (self.next_slot.keys()[slot_index].set.eql(set)) self.next_slot.swapRemoveAt(slot_index);
            }

            var free_index: usize = 0;
            while (free_index < self.free_runs.items.len) {
                if (self.free_runs.items[free_index].key.set.eql(set)) {
                    _ = self.free_runs.swapRemove(free_index);
                } else {
                    free_index += 1;
                }
            }
        }
    };
}

const testing = std.testing;

/// Depth 3 unless a test says otherwise, matching `VulkanConfig.max_frames_in_flight`'s default.
const TestTable = OffscreenRunTable(3);

fn setHandle() Gfx.ShaderData.SetHandle {
    return .next();
}

fn targetHandle() Gfx.OffscreenTarget.Handle {
    return .next();
}

/// Reserve and commit in one step, for tests that are not about the split.
fn place(
    table: anytype,
    set: Gfx.ShaderData.SetHandle,
    binding: u32,
    target: Gfx.OffscreenTarget.Handle,
    capacity: u32,
) !void {
    const reservation = try table.reserve(testing.allocator, set, binding, target, capacity);
    table.commit(reservation);
}

test "a run spans one element per frame in flight" {
    inline for (.{ 1, 2, 4 }) |frames| {
        var table: OffscreenRunTable(frames) = .{};
        defer table.deinit(testing.allocator);

        const set = setHandle();
        // Three targets in one binding must tile it without overlapping, which is the property that
        // breaks if a run is ever assumed to be one element wide.
        var seen: [frames * 3]bool = @splat(false);
        for (0..3) |_| {
            const target = targetHandle();
            try place(&table, set, 1, target, frames * 3);
            const base = table.find(set, target).?.base;
            for (0..frames) |slot| {
                const element = base + slot;
                try testing.expect(!seen[element]);
                seen[element] = true;
            }
        }
        for (seen) |element| try testing.expect(element);
    }
}

test "the first run starts at element zero" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    const target = targetHandle();
    try place(&table, set, 1, target, 16);
    try testing.expectEqual(@as(u32, 0), table.find(set, target).?.base);
}

test "releasing a target hands its run back rather than leaking it" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();

    // `SceneTarget.resize` destroys and recreates its target, so this is what a resize looks like
    // here. Twenty of them against a 16-element binding is the shape that used to exhaust it: without
    // reclamation the base climbs by `frames` each time and the sixth reservation fails.
    var highest: u32 = 0;
    for (0..20) |_| {
        const target = targetHandle();
        try place(&table, set, 1, target, 16);
        highest = @max(highest, table.find(set, target).?.base);
        table.releaseTarget(target);
    }

    try testing.expectEqual(@as(u32, 0), highest);
}

test "a reclaimed run is reused before fresh ground" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    const first = targetHandle();
    const second = targetHandle();
    try place(&table, set, 1, first, 16);
    try place(&table, set, 1, second, 16);

    const first_base = table.find(set, first).?.base;
    const second_base = table.find(set, second).?.base;
    try testing.expectEqual(@as(u32, 3), second_base - first_base);

    // Give back the *lower* run and take another: it must come back, not continue past `second`.
    table.releaseTarget(first);
    const third = targetHandle();
    try place(&table, set, 1, third, 16);
    try testing.expectEqual(first_base, table.find(set, third).?.base);
}

test "placing the same target twice is idempotent" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    const target = targetHandle();
    try place(&table, set, 1, target, 16);
    const base = table.find(set, target).?.base;

    // `FullscreenPass` calls this every frame and holds no map of its own, which only works because a
    // repeat reservation reports `.present` and consumes nothing.
    const again = try table.reserve(testing.allocator, set, 1, target, 16);
    try testing.expectEqual(TestTable.Reservation.present, again);
    table.commit(again);
    try testing.expectEqual(base, table.find(set, target).?.base);
}

test "an abandoned reservation consumes nothing" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    const abandoned = targetHandle();

    // This is the descriptor write failing: `reserve` ran, `commit` did not. The run must still be on
    // offer, and the cursor must not have moved — the old code took a recycled run off the free list
    // before the write, so a failure here lost it.
    _ = try table.reserve(testing.allocator, set, 1, abandoned, 16);
    try testing.expectEqual(@as(?TestTable.Placement, null), table.find(set, abandoned));

    const target = targetHandle();
    try place(&table, set, 1, target, 16);
    try testing.expectEqual(@as(u32, 0), table.find(set, target).?.base);
}

test "an abandoned reservation does not strand a reclaimed run" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    const first = targetHandle();
    try place(&table, set, 1, first, 16);
    table.releaseTarget(first);

    // The reclaimed run at 0 is what `reserve` offers; abandoning must leave it on the free list.
    _ = try table.reserve(testing.allocator, set, 1, targetHandle(), 16);

    const second = targetHandle();
    try place(&table, set, 1, second, 16);
    try testing.expectEqual(@as(u32, 0), table.find(set, second).?.base);
}

test "a binding is reported full rather than overrun" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const set = setHandle();
    // Room for two runs of three, not a third.
    try place(&table, set, 1, targetHandle(), 7);
    try place(&table, set, 1, targetHandle(), 7);
    try testing.expectError(
        error.OffscreenTableFull,
        table.reserve(testing.allocator, set, 1, targetHandle(), 7),
    );
}

test "bindings and sets each get their own run space" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const first_set = setHandle();
    const second_set = setHandle();
    const target = targetHandle();

    // The same target in two bindings of one set, and in a second set, is three independent runs —
    // each starting at zero, because the cursor is per (set, binding).
    try place(&table, first_set, 1, target, 16);
    try place(&table, first_set, 2, target, 16);
    try place(&table, second_set, 1, target, 16);

    try testing.expectEqual(@as(u32, 0), table.find(first_set, target).?.base);
    try testing.expectEqual(@as(u32, 0), table.find(second_set, target).?.base);
}

test "releasing a set forgets its runs without recycling them into another set" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const doomed = setHandle();
    const survivor = setHandle();
    const target = targetHandle();

    try place(&table, doomed, 1, target, 16);
    try place(&table, survivor, 1, target, 16);

    // `FullscreenPass.deinit` destroys its pool while a placement is live; the entries used to stay
    // keyed by a freed set handle for the rest of the process.
    table.releaseSet(doomed);
    try testing.expectEqual(@as(?TestTable.Placement, null), table.find(doomed, target));
    try testing.expectEqual(@as(u32, 0), table.find(survivor, target).?.base);

    // Nothing keyed by the freed set may survive — not the placement, not the binding cursor, not a
    // recycled run. The surviving set keeps its own, which is what makes `count` 1 rather than 0.
    try testing.expectEqual(@as(usize, 1), table.next_slot.count());
    try testing.expect(table.next_slot.keys()[0].set.eql(survivor));
    for (table.free_runs.items) |free_run| try testing.expect(!free_run.key.set.eql(doomed));
}

test "releasing a target releases its run in every set that holds one" {
    var table: TestTable = .{};
    defer table.deinit(testing.allocator);

    const first_set = setHandle();
    const second_set = setHandle();
    const target = targetHandle();
    try place(&table, first_set, 1, target, 16);
    try place(&table, second_set, 1, target, 16);

    table.releaseTarget(target);
    try testing.expectEqual(@as(?TestTable.Placement, null), table.find(first_set, target));
    try testing.expectEqual(@as(?TestTable.Placement, null), table.find(second_set, target));
}
