const std = @import("std");
const vk = @import("vulkan");

const core = @import("../core.zig");
const common = @import("../common.zig");

const max_supported_frames_in_flight = common.max_supported_frames_in_flight;

/// A command pool per frame in flight, behind one object.
///
/// Same shape as `ShaderData.TransientSetPool`, and for the same reason: the owner holds one of
/// these and never learns how many frames are in flight. Slot `i` is reset at the start of every
/// frame that lands on it, which is safe only because `RenderContext.begin` has already waited on
/// that slot's submission tracker.
///
/// `RenderContext` is the sole owner and there is no handle for one. It used to be an engine-visible
/// resource that each render system created, which bought nothing — a pool has no configuration to
/// differ by — and cost a `vkResetCommandPool` per system per frame. See `core/renderer/Frame.zig`.
/// A second instance is warranted only per recording *thread*, since pools are externally
/// synchronised.
///
/// Command buffers are allocated lazily and kept across frames — `used[i]` rewinds on reset rather
/// than freeing, so a steady-state frame allocates nothing.
pub const PerFrameCommandPool = struct {
    pools: [max_supported_frames_in_flight]vk.CommandPool,
    buffers: [max_supported_frames_in_flight]std.ArrayList(vk.CommandBufferProxy),
    used: [max_supported_frames_in_flight]usize,
    /// How many of the arrays above are live. Recorded at creation so teardown uses the count this
    /// pool was built with, not whatever the current policy happens to be.
    slot_count: u32,

    pub fn create(core_handles: *const core.Handles, queue_family_index: u32) !PerFrameCommandPool {
        const slot_count = core_handles.max_frames_in_flight;
        var pools: [max_supported_frames_in_flight]vk.CommandPool = undefined;
        var initialized: usize = 0;
        errdefer for (pools[0..initialized]) |pool| {
            core_handles.device.destroyCommandPool(pool, core_handles.vk_allocator);
        };

        for (pools[0..slot_count]) |*pool| {
            pool.* = try core_handles.device.createCommandPool(&vk.CommandPoolCreateInfo{
                .queue_family_index = queue_family_index,
                .flags = .{ .reset_command_buffer_bit = true },
            }, core_handles.vk_allocator);
            initialized += 1;
        }

        return .{
            .pools = pools,
            .buffers = @splat(.empty),
            .used = @splat(0),
            .slot_count = slot_count,
        };
    }

    pub fn destroy(self: *PerFrameCommandPool, allocator: std.mem.Allocator, core_handles: *const core.Handles) void {
        for (self.buffers[0..self.slot_count], self.pools[0..self.slot_count]) |*buffers, pool| {
            for (buffers.items) |buffer| {
                core_handles.device.freeCommandBuffers(pool, @ptrCast(&buffer.handle));
            }
            buffers.deinit(allocator);
            core_handles.device.destroyCommandPool(pool, core_handles.vk_allocator);
        }
    }

    /// Hand out the next command buffer for `frame_index`, allocating one if this frame has
    /// already used every buffer allocated so far. The returned buffer is not yet recording.
    pub fn acquire(
        self: *PerFrameCommandPool,
        allocator: std.mem.Allocator,
        core_handles: *const core.Handles,
        frame_index: usize,
    ) !vk.CommandBufferProxy {
        const buffers = &self.buffers[frame_index];
        const used = self.used[frame_index];

        if (used == buffers.items.len) {
            var raw: vk.CommandBuffer = undefined;
            try core_handles.device.allocateCommandBuffers(&vk.CommandBufferAllocateInfo{
                .command_buffer_count = 1,
                .command_pool = self.pools[frame_index],
                .level = .primary,
            }, @ptrCast(&raw));
            errdefer core_handles.device.freeCommandBuffers(self.pools[frame_index], @ptrCast(&raw));

            try buffers.append(allocator, vk.CommandBufferProxy.init(raw, core_handles.device.wrapper));
        }

        self.used[frame_index] += 1;
        return buffers.items[used];
    }

    pub fn reset(self: *PerFrameCommandPool, core_handles: *const core.Handles, frame_index: usize) !void {
        try core_handles.device.resetCommandPool(self.pools[frame_index], .{});
        self.used[frame_index] = 0;
    }
};
