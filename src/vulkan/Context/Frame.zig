const vk = @import("vulkan");
const Queue = @import("Queue.zig");

const Frame = @This();

cmd_pool: vk.CommandPool,
cmd_buffer: vk.CommandBufferProxy,
in_flight_fence: vk.Fence,

pub fn init(device: vk.DeviceProxy, queue_family_index: u32, vk_allocator: ?*const vk.AllocationCallbacks) !Frame {
    const cmd_pool = try device.createCommandPool(&vk.CommandPoolCreateInfo{
        .queue_family_index = queue_family_index,
        .flags = .{ .reset_command_buffer_bit = true },
    }, vk_allocator);
    errdefer device.destroyCommandPool(cmd_pool, vk_allocator);

    var cmd_buffer_raw: vk.CommandBuffer = undefined;
    try device.allocateCommandBuffers(&vk.CommandBufferAllocateInfo{
        .command_buffer_count = 1,
        .command_pool = cmd_pool,
        .level = .primary,
    }, @ptrCast(&cmd_buffer_raw));
    errdefer device.freeCommandBuffers(cmd_pool, @ptrCast(&cmd_buffer_raw));

    const cmd_buffer = vk.CommandBufferProxy.init(
        cmd_buffer_raw,
        device.wrapper,
    );

    const in_fligth_fence = try device.createFence(
        &vk.FenceCreateInfo{ .flags = .{ .signaled_bit = true } },
        vk_allocator,
    );
    errdefer device.destroyFence(in_fligth_fence, vk_allocator);

    return .{
        .cmd_pool = cmd_pool,
        .cmd_buffer = cmd_buffer,
        .in_flight_fence = in_fligth_fence,
    };
}

pub fn deinit(self: *Frame, device: vk.DeviceProxy, vk_allocator: ?*const vk.AllocationCallbacks) void {
    device.destroyFence(self.in_flight_fence, vk_allocator);
    device.freeCommandBuffers(self.cmd_pool, @ptrCast(&self.cmd_buffer.handle));
    device.destroyCommandPool(self.cmd_pool, vk_allocator);
}
