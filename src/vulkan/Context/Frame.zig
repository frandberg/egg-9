const std = @import("std");
const vk = @import("vulkan");

const Frame = @This();

const log = std.log.scoped(.vk_frame);

arena: std.heap.ArenaAllocator,
device: vk.DeviceProxy,
cmd_pool: vk.CommandPool,
cmd_buffer: vk.CommandBufferProxy,
in_flight_fence: vk.Fence,

sync: Sync,
current_render_pass: ?RenderPassState = null,

pub const Sync = struct {
    wait: std.MultiArrayList(WaitSync) = .empty,
    signal: std.ArrayList(vk.Semaphore) = .empty,

    const WaitSync = struct {
        semaphore: vk.Semaphore,
        stage: vk.PipelineStageFlags,
    };
};

pub const RenderPassState = struct {
    cmd_buffer: vk.CommandBufferProxy,
};

pub fn init(
    allocator: std.mem.Allocator,
    device: vk.DeviceProxy,
    queue_family_index: u32,
    vk_allocator: ?*const vk.AllocationCallbacks,
) Frame {
    const cmd_pool = device.createCommandPool(&vk.CommandPoolCreateInfo{
        .queue_family_index = queue_family_index,
        .flags = .{ .reset_command_buffer_bit = true },
    }, vk_allocator) catch unreachable;

    var cmd_buffer_raw: vk.CommandBuffer = undefined;
    device.allocateCommandBuffers(&vk.CommandBufferAllocateInfo{
        .command_buffer_count = 1,
        .command_pool = cmd_pool,
        .level = .primary,
    }, @ptrCast(&cmd_buffer_raw)) catch unreachable;

    const cmd_buffer = vk.CommandBufferProxy.init(
        cmd_buffer_raw,
        device.wrapper,
    );

    const in_flight_fence = device.createFence(
        &vk.FenceCreateInfo{ .flags = .{ .signaled_bit = true } },
        vk_allocator,
    ) catch unreachable;

    const arena = std.heap.ArenaAllocator.init(allocator);

    return .{
        .arena = arena,
        .device = device,
        .cmd_pool = cmd_pool,
        .cmd_buffer = cmd_buffer,
        .in_flight_fence = in_flight_fence,
        .sync = .{},
        .current_render_pass = null,
    };
}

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

pub fn addWaitSemaphore(self: *Frame, semaphore: vk.Semaphore, stage: vk.PipelineStageFlags) !void {
    try self.sync.wait.append(self.arena.allocator(), .{
        .semaphore = semaphore,
        .stage = stage,
    });
}

pub fn addSignalSemaphore(self: *Frame, semaphore: vk.Semaphore) !void {
    try self.sync.signal.append(self.arena.allocator(), semaphore);
}

fn reset(self: *Frame) !void {
    self.sync = .{};
    self.current_render_pass = null;

    try self.device.resetFences(@ptrCast(&self.in_flight_fence));
    try self.device.resetCommandPool(self.cmd_pool, .{});
    _ = self.arena.reset(.free_all);
}

pub fn deinit(self: *Frame, vk_allocator: ?*const vk.AllocationCallbacks) void {
    const result = self.device.waitForFences(@ptrCast(&self.in_flight_fence), .true, std.math.maxInt(u64)) catch unreachable;
    if (result != .success) {
        log.err("Failed to wait for fence", .{});
    }

    self.device.destroyFence(self.in_flight_fence, vk_allocator);
    self.device.freeCommandBuffers(self.cmd_pool, @ptrCast(&self.cmd_buffer.handle));
    self.device.destroyCommandPool(self.cmd_pool, vk_allocator);
    self.arena.deinit();
}
