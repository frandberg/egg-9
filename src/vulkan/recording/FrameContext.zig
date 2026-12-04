const std = @import("std");
const vk = @import("vulkan");
const Queue = @import("../device/Queue.zig");
const Image = @import("../resources/Image.zig");

const FrameContext = @This();

arena: std.heap.ArenaAllocator,
acquired_targets: std.ArrayList(AcquiredTarget),
/// Set when this slot's frame is submitted, cleared once the GPU has finished it. Waiting on it is
/// what paces the CPU against the GPU.
ticket: ?Queue.SubmissionTicket = null,

const AcquiredTarget = struct {
    image: *Image,
    final_usage: Image.Usage,
};

pub fn init(backing: std.mem.Allocator) FrameContext {
    return .{
        .arena = std.heap.ArenaAllocator.init(backing),
        .acquired_targets = .empty,
    };
}

pub fn deinit(self: *FrameContext) void {
    self.arena.deinit();
}

pub fn begin(self: *FrameContext) void {
    self.reset();
}

/// Restore every target acquired this frame to the usage it was registered with.
///
/// `cmd_buffer` must be the *last* command buffer vended this frame: these transitions have to be
/// recorded after all the work that used the targets. A frame with acquired targets always has at
/// least one command buffer, since targets are only acquired inside `beginRenderPass`.
pub fn end(self: *FrameContext, cmd_buffer: vk.CommandBufferProxy) void {
    for (self.acquired_targets.items) |acquired_target| {
        acquired_target.image.transition(cmd_buffer, acquired_target.final_usage);
    }
}

pub fn addTarget(self: *FrameContext, image: *Image, final_usage: Image.Usage) std.mem.Allocator.Error!void {
    try self.acquired_targets.append(
        self.arena.allocator(),
        .{ .image = image, .final_usage = final_usage },
    );
}

pub fn allocator(self: *FrameContext) std.mem.Allocator {
    return self.arena.allocator();
}

pub fn reset(self: *FrameContext) void {
    self.acquired_targets = .empty;
    _ = self.arena.reset(.free_all);
}
