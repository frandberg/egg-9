const std = @import("std");
const engine = @import("engine");

const CommandBuffer = engine.Application.CommandBuffer;
const Command = engine.Application.Command;

arena: std.heap.ArenaAllocator,
queue: std.ArrayList(Command),

const CommandQueue = @This();

pub fn init(allocator: std.mem.Allocator) !CommandQueue {
    return .{
        .arena = .init(allocator),
        .queue = .empty,
    };
}

pub fn deinit(self: *CommandQueue) void {
    self.queue.deinit(self.arena.allocator());
    self.arena.deinit();
}

pub fn commands(self: *const CommandQueue) []const Command {
    return self.queue.items;
}
pub fn reset(self: *CommandQueue) void {
    _ = self.arena.reset(.retain_capacity);
    self.queue = .empty;
}

pub fn initCommandBuffer(self: *CommandQueue) CommandBuffer {
    return .{
        .allocator = self.arena.allocator(),
        .commands = .empty,
    };
}

pub fn submitCommandBuffer(self: *CommandQueue, command_buffer: *CommandBuffer) void {
    self.queue.appendSlice(self.arena.allocator(), command_buffer.commands.items) catch @panic("OOM");
    command_buffer.commands = .empty;
}
