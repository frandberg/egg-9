const Gfx = @import("../graphics/Graphics.zig");
const CommandPool = Gfx.CommandPool;

pub const CommandBuffer = @import("CommandBuffer.zig");

const Frame = @This();

ctx: *anyopaque,
vtab: *const VTab,

/// Vend a command buffer from `pool` for this frame.
///
/// The buffer is already recording and stays valid until the frame ends; it is submitted for you,
/// in the order it was vended. There is no matching `release` — the pool's frame slot is recycled
/// once the GPU is done with it, which is why `pool` must be a `.per_frame` pool.
pub fn commandBuffer(self: Frame, pool: CommandPool.Handle) !CommandBuffer {
    return try self.vtab.commandBuffer(self.ctx, pool);
}

pub const VTab = struct {
    commandBuffer: *const fn (*anyopaque, CommandPool.Handle) anyerror!CommandBuffer,
};
