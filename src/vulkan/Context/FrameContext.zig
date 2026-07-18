const std = @import("std");
const vk = @import("vulkan");
const common = @import("../common.zig");
const Core = @import("Core.zig");
const Queue = @import("Queue.zig");

const FrameContext = @This();
const max_frames_in_flight = common.max_frames_in_flight;

core_handles: Core.Handles,
slots: [max_frames_in_flight]Slot,
current_slot_index: ?usize = null,

pub const Slot = struct {
    arena: std.heap.ArenaAllocator,
    core_handles: Core.Handles,
    cmd_pool: vk.CommandPool,
    cmd_buffer: vk.CommandBufferProxy,
    submission_tracker: Queue.SubmissionTracker = .{},
    has_active_render_pass: bool = false,

    fn init(
        allocator: std.mem.Allocator,
        core_handles: Core.Handles,
        queue_family_index: u32,
    ) !Slot {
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
            .cmd_buffer = cmd_buffer,
            .submission_tracker = .{},
            .has_active_render_pass = false,
        };
    }

    fn deinit(self: *Slot) void {
        self.core_handles.device.freeCommandBuffers(self.cmd_pool, @ptrCast(&self.cmd_buffer.handle));
        self.core_handles.device.destroyCommandPool(self.cmd_pool, self.core_handles.vk_allocator);
        self.arena.deinit();
    }

    fn begin(self: *Slot) !void {
        try self.reset();

        try self.submission_tracker.beginRecording();
        errdefer self.submission_tracker.cancel();

        try self.cmd_buffer.beginCommandBuffer(&.{});
    }

    fn end(self: *Slot, builder: *Queue.SubmissionBuilder) !void {
        try self.cmd_buffer.endCommandBuffer();
        try builder.trackSubmission(&self.submission_tracker);
        try builder.addCommandBuffer(self.cmd_buffer.handle);
    }

    fn reset(self: *Slot) !void {
        self.has_active_render_pass = false;
        try self.core_handles.device.resetCommandPool(self.cmd_pool, .{});
        _ = self.arena.reset(.free_all);
    }
};

pub fn init(
    allocator: std.mem.Allocator,
    core_handles: Core.Handles,
    queue_family_index: u32,
) !FrameContext {
    var slots: [max_frames_in_flight]Slot = undefined;
    var initialized: usize = 0;
    errdefer {
        for (slots[0..initialized]) |*slot| {
            slot.deinit();
        }
    }

    for (&slots) |*slot| {
        slot.* = try .init(allocator, core_handles, queue_family_index);
        initialized += 1;
    }

    return .{
        .core_handles = core_handles,
        .slots = slots,
        .current_slot_index = null,
    };
}

pub fn deinit(self: *FrameContext) void {
    for (&self.slots) |*slot| {
        slot.submission_tracker.cancel();
        slot.submission_tracker.waitAndReset(self.core_handles.device, std.math.maxInt(u64)) catch {};
        slot.deinit();
    }
}

pub fn beginFrame(self: *FrameContext, frame_index: usize) !void {
    if (self.current_slot_index != null) return error.FrameAlreadyActive;

    const slot_index = frame_index % max_frames_in_flight;
    const slot = &self.slots[slot_index];

    try slot.submission_tracker.waitAndReset(self.core_handles.device, std.math.maxInt(u64));

    try slot.begin();

    self.current_slot_index = slot_index;
}

pub fn currentFrame(self: *FrameContext) ?*Slot {
    const slot_index = self.current_slot_index orelse return null;
    return &self.slots[slot_index];
}

pub fn endFrame(self: *FrameContext, builder: *Queue.SubmissionBuilder) !void {
    const slot = self.currentFrame() orelse return error.NoActiveFrame;
    if (slot.has_active_render_pass) return error.RenderPassStillActive;

    try slot.end(builder);
    self.current_slot_index = null;
}

pub fn cancelFrame(self: *FrameContext) void {
    if (self.currentFrame()) |slot| {
        slot.submission_tracker.cancel();
    }
    self.current_slot_index = null;
}
