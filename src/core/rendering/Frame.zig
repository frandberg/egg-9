const CommandBuffer = @import("CommandBuffer.zig");

const boundary = @import("../boundary/boundary.zig");

const Frame = @This();

/// What vending a command buffer can fail with: the recorder's set (`CommandBuffer.Error`).
pub const Error = CommandBuffer.Error;

ctx: *anyopaque,
vtab: *const VTab,

/// Vend a command buffer for this frame.
///
/// The buffer is already recording and stays valid until the frame ends; it is submitted for you, in
/// the order it was vended. There is no matching `release`, and no pool to pass: the backend owns
/// the pools and recycles a frame's once the GPU is done with it.
pub fn commandBuffer(self: Frame) Error!CommandBuffer {
    return self.vtab.commandBuffer(self.ctx) catch |err| return boundary.receive(Error, err);
}

pub const VTab = struct {
    commandBuffer: *const fn (*anyopaque) Error!CommandBuffer,
};
