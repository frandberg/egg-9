const std = @import("std");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const layer = @import("layer.zig");

const ApplicationContext = @This();

ws: WindowSystem,
gfx: Graphics,
cmd_queue: CommandQueue,

pub fn init(allocator: std.mem.Allocator, ws_ctx: WindowSystem.Context, gfx_ctx: Graphics.Context) ApplicationContext {
    const ws = WindowSystem.init(allocator, ws_ctx, gfx_ctx);
    errdefer ws.deinit();

    const gfx = Graphics.init(allocator, gfx_ctx);
    errdefer gfx.deinit();

    const cmd_queue = CommandQueue.init(allocator);
    errdefer cmd_queue.deinit();

    return .{
        .ws = ws,
        .gfx = gfx,
        .cmd_queue = cmd_queue,
    };
}

pub fn deinit(self: *ApplicationContext) void {
    self.cmd_queue.deinit();
    self.gfx.deinit();
    self.ws.deinit();
}

pub fn pushLayer(self: *ApplicationContext, new_layer: layer.Layer) void {
    self.cmd_queue.push(Command{ .push_layer = new_layer }) catch unreachable;
}

pub fn popLayer(self: *ApplicationContext, off_layer: layer.Layer) void {
    self.cmd_queue.push(Command{ .pop_layer = off_layer }) catch unreachable;
}

pub fn quit(self: *ApplicationContext) void {
    self.cmd_queue.push(Command{ .quit = {} }) catch unreachable;
}

const CommandQueue = struct {
    allocator: std.mem.Allocator,
    commands: std.ArrayList(Command) = .empty,
    mutex: std.atomic.Mutex = .unlocked,

    fn init(allocator: std.mem.Allocator) CommandQueue {
        return .{ .allocator = allocator };
    }
    fn deinit(self: *CommandQueue) void {
        while (self.mutex.tryLock()) {
            std.Thread.yield() catch {};
        }
        defer self.mutex.unlock();
        self.commands.deinit(self.allocator);
    }

    fn push(self: *CommandQueue, command: Command) !void {
        while (!self.mutex.tryLock()) {
            std.Thread.yield() catch {};
        }
        defer self.mutex.unlock();

        try self.commands.append(self.allocator, command);
    }
};

pub const Command = union(enum) {
    push_layer: layer.Layer,
    pop_layer: layer.Layer,
    quit: void,
};
