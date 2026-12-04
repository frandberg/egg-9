//! The device's bindless tables: one texture array and one sampler array, each alone in a descriptor
//! set that lives as long as the device — the textures set 0 of every pipeline layout, the samplers
//! set 1 (`src/core/gpu/bindless.glsl`).
//!
//! A texture gets one index when it is created and keeps it until it is destroyed, and anything may
//! sample it by that number; a sampler likewise. Nothing above the backend sees the layout, the pool
//! or the set: what it sees is an index (`Gpu.Context.textureIndex`; `src/vulkan/CLAUDE.md`).
//!
//! Both bindings are partially bound, update-after-bind and update-unused-while-pending: most of the
//! array is unwritten, elements are filled while the set is bound by frames in flight, and an element
//! is only ever written while nothing can be sampling it — a fresh index, or one whose texture was
//! destroyed, and every destroy waits for the device to go idle first.

const std = @import("std");
const vk = @import("vulkan");

const device = @import("../device/device.zig");

const GlobalTables = @This();

/// The sets every pipeline layout begins with, in set order: the textures, then the samplers.
layouts: [2]vk.DescriptorSetLayout,
pool: vk.DescriptorPool,
sets: [2]vk.DescriptorSet,
textures: Indices,
samplers: Indices,

pub const Capacity = struct {
    textures: u32,
    samplers: u32,
};

/// What `init` fails with: the layout, pool and sets Vulkan makes, and a table of no entries.
pub const InitError = vk.DeviceWrapper.CreateDescriptorSetLayoutError || vk.DeviceWrapper.CreateDescriptorPoolError || vk.DeviceWrapper.AllocateDescriptorSetsError || error{GlobalTableEmpty};

pub fn init(core_handles: *const device.Handles, capacity: Capacity) InitError!GlobalTables {
    if (capacity.textures == 0 or capacity.samplers == 0) return error.GlobalTableEmpty;

    // Update-after-bind on a sampler binding is covered by the sampled-image update-after-bind
    // feature (VUID-VkDescriptorSetLayoutBindingFlagsCreateInfo-descriptorBindingSampledImageUpdateAfterBind-03002
    // names `SAMPLER` with it), which device selection already requires.
    const texture_layout = try createLayout(core_handles, .sampled_image, capacity.textures);
    errdefer core_handles.device.destroyDescriptorSetLayout(texture_layout, core_handles.vk_allocator);
    const sampler_layout = try createLayout(core_handles, .sampler, capacity.samplers);
    errdefer core_handles.device.destroyDescriptorSetLayout(sampler_layout, core_handles.vk_allocator);
    const layouts: [2]vk.DescriptorSetLayout = .{ texture_layout, sampler_layout };

    const pool_sizes = [_]vk.DescriptorPoolSize{
        .{ .type = .sampler, .descriptor_count = capacity.samplers },
        .{ .type = .sampled_image, .descriptor_count = capacity.textures },
    };
    const pool = try core_handles.device.createDescriptorPool(&.{
        .flags = .{ .update_after_bind = true },
        .max_sets = layouts.len,
        .pool_size_count = pool_sizes.len,
        .p_pool_sizes = &pool_sizes,
    }, core_handles.vk_allocator);
    errdefer core_handles.device.destroyDescriptorPool(pool, core_handles.vk_allocator);

    var sets: [2]vk.DescriptorSet = undefined;
    try core_handles.device.allocateDescriptorSets(&.{
        .descriptor_pool = pool,
        .descriptor_set_count = layouts.len,
        .p_set_layouts = &layouts,
    }, &sets);

    return .{
        .layouts = layouts,
        .pool = pool,
        .sets = sets,
        .textures = .init(capacity.textures),
        .samplers = .init(capacity.samplers),
    };
}

pub fn deinit(self: *GlobalTables, allocator: std.mem.Allocator, core_handles: *const device.Handles) void {
    // The pool owns the sets.
    core_handles.device.destroyDescriptorPool(self.pool, core_handles.vk_allocator);
    for (self.layouts) |layout| core_handles.device.destroyDescriptorSetLayout(layout, core_handles.vk_allocator);
    self.textures.deinit(allocator);
    self.samplers.deinit(allocator);
}

/// Point texture elements `first..first + views.len` at `views`.
pub fn writeTextures(self: *const GlobalTables, core_handles: *const device.Handles, first: u32, views: []const vk.ImageView) void {
    var infos: [8]vk.DescriptorImageInfo = undefined;
    std.debug.assert(views.len <= infos.len);
    for (views, infos[0..views.len]) |view, *info| info.* = .{
        .sampler = .null_handle,
        .image_view = view,
        .image_layout = .shader_read_only_optimal,
    };
    const write = vk.WriteDescriptorSet{
        .dst_set = self.sets[0],
        .dst_binding = 0,
        .dst_array_element = first,
        .descriptor_count = @intCast(views.len),
        .descriptor_type = .sampled_image,
        .p_image_info = &infos,
        .p_buffer_info = undefined,
        .p_texel_buffer_view = undefined,
    };
    core_handles.device.updateDescriptorSets(&.{write}, &.{});
}

pub fn writeSampler(self: *const GlobalTables, core_handles: *const device.Handles, index: u32, sampler: vk.Sampler) void {
    const info = vk.DescriptorImageInfo{
        .sampler = sampler,
        .image_view = .null_handle,
        .image_layout = .undefined,
    };
    const write = vk.WriteDescriptorSet{
        .dst_set = self.sets[1],
        .dst_binding = 0,
        .dst_array_element = index,
        .descriptor_count = 1,
        .descriptor_type = .sampler,
        .p_image_info = @ptrCast(&info),
        .p_buffer_info = undefined,
        .p_texel_buffer_view = undefined,
    };
    core_handles.device.updateDescriptorSets(&.{write}, &.{});
}

/// A set's layout of one bindless array of `count` elements of `descriptor_type`, at binding 0.
fn createLayout(core_handles: *const device.Handles, descriptor_type: vk.DescriptorType, count: u32) vk.DeviceWrapper.CreateDescriptorSetLayoutError!vk.DescriptorSetLayout {
    const binding = vk.DescriptorSetLayoutBinding{
        .binding = 0,
        .descriptor_type = descriptor_type,
        .descriptor_count = count,
        .stage_flags = .{ .vertex = true, .fragment = true },
        .p_immutable_samplers = null,
    };
    const bindless: vk.DescriptorBindingFlags = .{
        .partially_bound = true,
        .update_after_bind = true,
        .update_unused_while_pending = true,
    };
    const flags_info = vk.DescriptorSetLayoutBindingFlagsCreateInfo{
        .binding_count = 1,
        .p_binding_flags = @ptrCast(&bindless),
    };
    return core_handles.device.createDescriptorSetLayout(&.{
        .binding_count = 1,
        .p_bindings = @ptrCast(&binding),
        .p_next = &flags_info,
        .flags = .{ .update_after_bind_pool = true },
    }, core_handles.vk_allocator);
}

/// Hands out elements of one array: single ones for textures and samplers, contiguous runs for
/// offscreen targets (one element per frame slot, so the recorder can add the slot to a base).
///
/// Freed elements go back on a list of free runs, kept sorted and coalesced, and allocation is
/// first-fit over that list before the high-water mark advances — so a window dragged through many
/// sizes, destroying and recreating its scene images each time, reuses the same elements rather than
/// walking off the end of the table.
pub const Indices = struct {
    capacity: u32,
    /// Elements at or above this have never been handed out.
    next: u32 = 0,
    /// Runs below `next` that are free, sorted by start, never adjacent (adjacent ones are merged).
    free: std.ArrayListUnmanaged(Run) = .empty,

    pub const Run = struct { start: u32, len: u32 };

    pub fn init(capacity: u32) Indices {
        return .{ .capacity = capacity };
    }

    pub fn deinit(self: *Indices, allocator: std.mem.Allocator) void {
        self.free.deinit(allocator);
    }

    /// The first `count` consecutive free elements. `error.TableFull` when there are none.
    pub fn take(self: *Indices, count: u32) error{TableFull}!u32 {
        for (self.free.items, 0..) |*run, i| {
            if (run.len < count) continue;
            const start = run.start;
            if (run.len == count) {
                _ = self.free.orderedRemove(i);
            } else {
                run.start += count;
                run.len -= count;
            }
            return start;
        }
        if (self.next + count > self.capacity) return error.TableFull;
        const start = self.next;
        self.next += count;
        return start;
    }

    /// Hand back what `take` gave. Reserves before it changes anything, so a failure leaves the
    /// allocator as it was — the caller still owns the run and may try again.
    pub fn give(self: *Indices, allocator: std.mem.Allocator, start: u32, count: u32) std.mem.Allocator.Error!void {
        // At the top: shrink the high-water mark instead of recording a run, and absorb any free run
        // that now touches it.
        if (start + count == self.next) {
            self.next = start;
            while (self.free.items.len > 0) {
                const last = self.free.items[self.free.items.len - 1];
                if (last.start + last.len != self.next) break;
                self.next = last.start;
                _ = self.free.pop();
            }
            return;
        }
        try self.free.ensureUnusedCapacity(allocator, 1);
        var at: usize = 0;
        while (at < self.free.items.len and self.free.items[at].start < start) at += 1;
        // Merge with the run before and/or after when they touch.
        const merges_before = at > 0 and self.free.items[at - 1].start + self.free.items[at - 1].len == start;
        const merges_after = at < self.free.items.len and start + count == self.free.items[at].start;
        if (merges_before and merges_after) {
            self.free.items[at - 1].len += count + self.free.items[at].len;
            _ = self.free.orderedRemove(at);
        } else if (merges_before) {
            self.free.items[at - 1].len += count;
        } else if (merges_after) {
            self.free.items[at].start = start;
            self.free.items[at].len += count;
        } else {
            self.free.insertAssumeCapacity(at, .{ .start = start, .len = count });
        }
    }
};

test "indices are reused after being given back, and runs coalesce" {
    const allocator = std.testing.allocator;
    var indices = Indices.init(8);
    defer indices.deinit(allocator);

    try std.testing.expectEqual(@as(u32, 0), try indices.take(1));
    try std.testing.expectEqual(@as(u32, 1), try indices.take(3));
    try std.testing.expectEqual(@as(u32, 4), try indices.take(1));
    // A run of three in the middle comes back; a single one fits in it and is placed at its start.
    try indices.give(allocator, 1, 3);
    try std.testing.expectEqual(@as(u32, 1), try indices.take(1));
    // Two left there (2, 3); a run of three does not fit, so it goes to the top, filling it.
    try std.testing.expectEqual(@as(u32, 5), try indices.take(3));
    // Singles still fit in the hole, first fit, and then nothing does.
    try std.testing.expectEqual(@as(u32, 2), try indices.take(1));
    try std.testing.expectEqual(@as(u32, 3), try indices.take(1));
    try std.testing.expectError(error.TableFull, indices.take(1));
}

test "freed runs merge with their neighbors and with the top" {
    const allocator = std.testing.allocator;
    var indices = Indices.init(12);
    defer indices.deinit(allocator);
    for (0..4) |i| try std.testing.expectEqual(@as(u32, @intCast(i * 3)), try indices.take(3));
    try indices.give(allocator, 3, 3);
    try indices.give(allocator, 6, 3);
    // 3..8 is one run now: a run of six fits there.
    try std.testing.expectEqual(@as(u32, 3), try indices.take(6));
    try indices.give(allocator, 9, 3);
    try indices.give(allocator, 3, 6);
    // Everything above 3 is free and has been folded back into the high-water mark.
    try std.testing.expectEqual(@as(u32, 3), indices.next);
    try std.testing.expectEqual(@as(usize, 0), indices.free.items.len);
}
