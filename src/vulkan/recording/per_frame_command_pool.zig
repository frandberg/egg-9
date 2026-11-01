const std = @import("std");
const vk = @import("vulkan");

const device = @import("../device/device.zig");

/// A command pool per frame in flight, behind one object.
///
/// Same shape as `Buffer.Slots`, and for the same reason: the owner holds one of these and never
/// learns how many frames are in flight. Slot `i` is reset at the start of every frame that lands on
/// it, which is safe only because `RenderContext.begin` has already waited on that slot's
/// `Queue.SubmissionTicket`.
///
/// `RenderContext` is the sole owner, and there is no handle for one (`src/vulkan/CLAUDE.md`).
///
/// Command buffers are allocated lazily and kept across frames — `used[i]` rewinds on reset rather
/// than freeing, so a steady-state frame allocates nothing.
/// What `create` fails with: Vulkan's pools and command buffers.
pub const CreateError = vk.DeviceWrapper.CreateCommandPoolError || vk.DeviceWrapper.AllocateCommandBuffersError;

pub fn PerFrameCommandPool(comptime frames: u32) type {
    return struct {
        pools: [frames]vk.CommandPool,
        buffers: [frames]std.ArrayList(vk.CommandBufferProxy),
        used: [frames]usize,

        const Self = @This();

        pub fn create(core_handles: *const device.Handles, queue_family_index: u32) (vk.DeviceWrapper.CreateCommandPoolError || vk.DeviceWrapper.AllocateCommandBuffersError)!Self {
            var pools: [frames]vk.CommandPool = undefined;
            var initialized: usize = 0;
            errdefer for (pools[0..initialized]) |pool| {
                core_handles.device.destroyCommandPool(pool, core_handles.vk_allocator);
            };

            for (&pools) |*pool| {
                pool.* = try core_handles.device.createCommandPool(&vk.CommandPoolCreateInfo{
                    .queue_family_index = queue_family_index,
                    .flags = .{ .reset_command_buffer = true },
                }, core_handles.vk_allocator);
                initialized += 1;
            }

            return .{
                .pools = pools,
                .buffers = @splat(.empty),
                .used = @splat(0),
            };
        }

        pub fn destroy(self: *Self, allocator: std.mem.Allocator, core_handles: *const device.Handles) void {
            for (&self.buffers, self.pools) |*buffers, pool| {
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
            self: *Self,
            allocator: std.mem.Allocator,
            core_handles: *const device.Handles,
            frame_index: usize,
        ) (std.mem.Allocator.Error || vk.DeviceWrapper.AllocateCommandBuffersError)!vk.CommandBufferProxy {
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

        pub fn reset(self: *Self, core_handles: *const device.Handles, frame_index: usize) vk.DeviceWrapper.ResetCommandPoolError!void {
            try core_handles.device.resetCommandPool(self.pools[frame_index], .{});
            self.used[frame_index] = 0;
        }
    };
}
