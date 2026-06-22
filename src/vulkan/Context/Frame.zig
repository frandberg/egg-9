const std = @import("std");
const vk = @import("vulkan");
const common = @import("../common.zig");
const Queue = @import("Queue.zig");
const ContextCore = @import("ContextCore.zig");

const Frame = @This();

const log = std.log.scoped(.vk_frame);

allocator: std.mem.Allocator,
//core: *const ContextCore,
device: vk.DeviceProxy,
cmd_pool: vk.CommandPool,
cmd_buffer: vk.CommandBufferProxy,
in_flight_fence: vk.Fence,

sync: *Sync,

pub const Sync = struct {
    wait: std.MultiArrayList(WaitSync) = .empty,
    signal: std.ArrayList(vk.Semaphore) = .empty,

    const WaitSync = struct {
        semaphore: vk.Semaphore,
        stage: vk.PipelineStageFlags,
    };
};

pub fn begin(self: *Frame) !void {
    const result = try self.device.waitForFences(@ptrCast(&self.in_flight_fence), .true, std.math.maxInt(u64));
    if (result != .success) {
        log.err("Failed to wait for fence", .{});
        return error.FailedToWaitForFence;
    }

    try self.reset();
    try self.cmd_buffer.beginCommandBuffer(&.{});
}

pub fn end(self: *const Frame, queue: vk.QueueProxy) !void {
    try self.cmd_buffer.endCommandBuffer();
    const submit_info = vk.SubmitInfo{
        .command_buffer_count = 1,
        .p_command_buffers = @ptrCast(&self.cmd_buffer.handle),
        .p_signal_semaphores = self.sync.signal.items.ptr,
        .signal_semaphore_count = @intCast(self.sync.signal.items.len),
        .p_wait_dst_stage_mask = self.sync.wait.items(.stage).ptr,
        .p_wait_semaphores = self.sync.wait.items(.semaphore).ptr,
        .wait_semaphore_count = @intCast(self.sync.wait.len),
    };
    try queue.submit(@ptrCast(&submit_info), self.in_flight_fence);
}

fn reset(self: *Frame) !void {
    self.sync.* = .{};

    try self.device.resetFences(@ptrCast(&self.in_flight_fence));
    try self.device.resetCommandPool(self.cmd_pool, .{});
}

pub const Handles = struct {
    cmd_pool: vk.CommandPool,
    cmd_buffer: vk.CommandBufferProxy,
    in_flight_fence: vk.Fence,

    pub fn init(device: vk.DeviceProxy, queue_family_index: u32, vk_allocator: ?*const vk.AllocationCallbacks) !Handles {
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

    pub fn deinit(self: *Handles, device: vk.DeviceProxy, vk_allocator: ?*const vk.AllocationCallbacks) void {
        const result = device.waitForFences(@ptrCast(&self.in_flight_fence), .true, std.math.maxInt(u64)) catch unreachable;
        if (result != .success) {
            log.err("Failed to wait for fence", .{});
        }

        device.destroyFence(self.in_flight_fence, vk_allocator);
        device.freeCommandBuffers(self.cmd_pool, @ptrCast(&self.cmd_buffer.handle));
        device.destroyCommandPool(self.cmd_pool, vk_allocator);
    }
};
