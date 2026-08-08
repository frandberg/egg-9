const std = @import("std");
const engine = @import("engine");

pub fn CommandQueue(comptime caps: engine.PlatformCapabilities) type {
    return struct {
        arena: std.heap.ArenaAllocator,
        queue: std.ArrayList(engine.Command(caps)),

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator) !Self {
            return .{
                .arena = .init(allocator),
                .queue = .empty,
            };
        }

        pub fn deinit(self: *Self) void {
            self.queue.deinit(self.arena.allocator());
            self.arena.deinit();
        }

        pub fn commands(self: *const Self) []const engine.Command(caps) {
            return self.queue.items;
        }

        pub fn reset(self: *Self) void {
            _ = self.arena.reset(.retain_capacity);
            self.queue = .empty;
        }

        pub fn initCommandBuffer(self: *Self) engine.CommandBuffer(caps) {
            return .{
                .allocator = self.arena.allocator(),
                .commands = .empty,
            };
        }

        pub fn submitCommandBuffer(self: *Self, command_buffer: *engine.CommandBuffer(caps)) void {
            self.queue.appendSlice(self.arena.allocator(), command_buffer.commands.items) catch @panic("OOM");
            command_buffer.commands = .empty;
        }
    };
}
