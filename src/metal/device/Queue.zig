//! A command queue and its timeline: a shared event each submission signals the next value of, so
//! "has this submission finished" is a comparison, as on a Vulkan timeline semaphore.

const std = @import("std");
const darwin = @import("darwin");

const metal = darwin.metal;

const Queue = @This();

queue: *metal.CommandQueue,
event: *metal.SharedEvent,
/// The value the next submission signals; every value below it has been handed to one.
next_value: u64 = 1,

/// What `wait` fails with: the timeline still short of the value after `wait_timeout_ms`, which only
/// a device that stopped completing work causes.
pub const WaitError = error{TimelineWaitTimeout};

const wait_timeout_ms = 10_000;

pub fn init(device: *metal.Device) error{OutOfDeviceMemory}!Queue {
    const queue = device.newCommandQueue() orelse return error.OutOfDeviceMemory;
    errdefer queue.release();
    const event = device.newSharedEvent() orelse return error.OutOfDeviceMemory;
    return .{ .queue = queue, .event = event };
}

pub fn deinit(self: *Queue) void {
    self.event.release();
    self.queue.release();
}

/// The value the next submission signals. A resource recorded against it is safe once
/// `completedValue` reaches it.
pub fn pendingValue(self: *const Queue) u64 {
    return self.next_value;
}

/// The highest value a finished submission signaled.
pub fn completedValue(self: *const Queue) u64 {
    return self.event.signaledValue();
}

/// Has `command_buffer` signal the next value when it finishes, and returns that value. Encoded
/// before the command buffer is committed.
pub fn signalNext(self: *Queue, command_buffer: *metal.CommandBuffer) u64 {
    const value = self.next_value;
    command_buffer.encodeSignalEvent(self.event, value);
    self.next_value += 1;
    return value;
}

/// Blocks until the timeline reaches `value`.
pub fn wait(self: *const Queue, value: u64) WaitError!void {
    if (self.event.signaledValue() >= value) return;
    if (!self.event.waitUntilSignaledValue(value, wait_timeout_ms)) return error.TimelineWaitTimeout;
}

/// Blocks until everything submitted so far has finished.
pub fn waitIdle(self: *const Queue) WaitError!void {
    try self.wait(self.next_value - 1);
}
