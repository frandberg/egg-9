pub const CommandBuffer = @import("CommandBuffer.zig");

const boundary = @import("../boundary/boundary.zig");

const Frame = @This();

/// What vending a command buffer can fail with: the recorder's set (`CommandBuffer.Error`).
pub const Error = CommandBuffer.Error;

ctx: *anyopaque,
vtab: *const VTab,

/// Vend a command buffer for this frame.
///
/// The buffer is already recording and stays valid until the frame ends; it is submitted for you, in
/// the order it was vended. There is no matching `release` — the backing pool's frame slot is
/// recycled once the GPU is done with it.
///
/// **No pool argument, deliberately.** A command pool has nothing to differ by — one queue family,
/// one set of flags — so there was nothing for a caller to own, and every render system creating its
/// own cost a `vkResetCommandPool` per frame while doing nothing for correctness. What a pool needs
/// is the frame slot, and eventually the recording *thread*: pools are externally synchronised, so
/// the granularity that matters is one per (thread × frame slot), which is the backend's business.
/// Same reasoning as `CommandBuffer.offscreenTextureIndex` living on the recorder.
///
/// If a compute or transfer family ever needs its own, that arrives as an explicit overload beside
/// this one rather than by giving the default back a parameter.
pub fn commandBuffer(self: Frame) !CommandBuffer {
    return self.vtab.commandBuffer(self.ctx) catch |err| return boundary.receive(Error, err);
}

pub const VTab = struct {
    commandBuffer: *const fn (*anyopaque) Error!CommandBuffer,
};
