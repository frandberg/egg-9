const std = @import("std");
const vk = @import("vulkan");
const common = @import("../common.zig");
const Core = @import("../Core.zig");
const Queue = @import("../Queue.zig");
const engine_core = @import("core");
const RenderTarget = engine_core.Renderer.RenderTarget;
const Image = @import("../Resources/Image.zig");

const SurfaceHandle = engine_core.Graphics.SurfaceHandle;

const FrameContext = @This();
const max_frames_in_flight = common.max_frames_in_flight;

arena: std.heap.ArenaAllocator,
core_handles: Core.Handles,
cmd_pool: vk.CommandPool,
acquired_targets: std.ArrayList(AcquiredTarget),
cmd_buffer: vk.CommandBufferProxy,
submission_tracker: Queue.SubmissionTracker = .{},

const AcquiredTarget = struct {
    image: *Image,
    final_usage: Image.Usage,
};

pub fn init(allocator: std.mem.Allocator, core_handles: Core.Handles, queue_family_index: u32) !FrameContext {
    const cmd_pool = try core_handles.device.createCommandPool(&vk.CommandPoolCreateInfo{
        .queue_family_index = queue_family_index,
        .flags = .{ .reset_command_buffer_bit = true },
    }, core_handles.vk_allocator);
    errdefer core_handles.device.destroyCommandPool(cmd_pool, core_handles.vk_allocator);

    var cmd_buffer_raw: vk.CommandBuffer = undefined;
    try core_handles.device.allocateCommandBuffers(&vk.CommandBufferAllocateInfo{
        .command_buffer_count = 1,
        .command_pool = cmd_pool,
        .level = .primary,
    }, @ptrCast(&cmd_buffer_raw));

    const cmd_buffer = vk.CommandBufferProxy.init(
        cmd_buffer_raw,
        core_handles.device.wrapper,
    );

    return .{
        .arena = std.heap.ArenaAllocator.init(allocator),
        .core_handles = core_handles,
        .cmd_pool = cmd_pool,
        .acquired_targets = .empty,
        .cmd_buffer = cmd_buffer,
        .submission_tracker = .{},
    };
}

pub fn deinit(self: *FrameContext) void {
    self.core_handles.device.freeCommandBuffers(self.cmd_pool, @ptrCast(&self.cmd_buffer.handle));
    self.core_handles.device.destroyCommandPool(self.cmd_pool, self.core_handles.vk_allocator);
    self.arena.deinit();
}

pub fn begin(self: *FrameContext) !void {
    try self.reset();

    try self.submission_tracker.beginRecording();
    errdefer self.submission_tracker.cancel();

    try self.cmd_buffer.beginCommandBuffer(&.{});
}

pub fn end(self: *FrameContext) !void {
    for (self.acquired_targets.items) |acquired_target| {
        acquired_target.image.transition(self.cmd_buffer, acquired_target.final_usage);
    }
    try self.cmd_buffer.endCommandBuffer();
}

pub fn submit(self: *FrameContext, builder: *Queue.SubmissionBuilder) !void {
    try builder.trackSubmission(&self.submission_tracker);
    try builder.addCommandBuffer(self.cmd_buffer.handle);
}

pub fn addTarget(self: *FrameContext, image: *Image, final_usage: Image.Usage) !void {
    try self.acquired_targets.append(
        self.arena.allocator(),
        .{ .image = image, .final_usage = final_usage },
    );
}

pub fn reset(self: *FrameContext) !void {
    try self.core_handles.device.resetCommandPool(self.cmd_pool, .{});
    self.acquired_targets = .empty;
    _ = self.arena.reset(.free_all);
}
