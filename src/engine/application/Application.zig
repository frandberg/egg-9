const std = @import("std");
const layer = @import("layer.zig");
pub const Context = @import("Context.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");

const Application = @This();

allocator: std.mem.Allocator,
io: std.Io,

app_ctx: Context,
layer_manager: layer.Manager,

is_running: std.atomic.Value(bool) = .init(true),

pub const PlatformContext = struct {
    ws: WindowSystem.Context,
    gfx: Graphics.Context,
};

pub fn init(allocator: std.mem.Allocator, io: std.Io, platform: PlatformContext) Application {
    const app_ctx = Context.init(allocator, platform.ws, platform.gfx);
    const layer_manager = layer.Manager.init(allocator);

    return .{
        .allocator = allocator,
        .io = io,
        .app_ctx = app_ctx,
        .layer_manager = layer_manager,
    };
}

pub fn deinit(self: *Application) void {
    self.layer_manager.deinit(&self.app_ctx);
    self.app_ctx.deinit();
}

pub fn run(self: *Application) !void {
    var render_thread = try std.Thread.spawn(
        .{},
        renderLoop,
        .{self},
    );
    defer render_thread.join();

    try self.runLoop();
}

fn runLoop(self: *Application) !void {
    while (self.is_running.load(.monotonic) == true) {
        self.processEvents();
        self.processCommands();
    }
}

fn renderLoop(self: *Application) !void {
    while (self.is_running.load(.monotonic) == true) {
        self.app_ctx.gfx.ctx.beginFrame();
        self.app_ctx.gfx.ctx.endFrame();
    }
}

fn processEvents(self: *Application) void {
    self.layer_manager.processEvents(&self.app_ctx);
}

fn processCommands(self: *Application) void {
    while (!self.app_ctx.cmd_queue.mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer self.app_ctx.cmd_queue.mutex.unlock();
    for (self.app_ctx.cmd_queue.commands.items) |command| {
        self.processCommand(command);
    }

    self.app_ctx.cmd_queue.commands.clearAndFree(self.app_ctx.cmd_queue.allocator);
}

fn processCommand(self: *Application, command: Context.Command) void {
    switch (command) {
        .push_layer => |push_layer| self.layer_manager.pushLayer(push_layer, &self.app_ctx),
        .pop_layer => |pop_layer| self.layer_manager.popLayer(pop_layer, &self.app_ctx),
        .quit => self.is_running.store(false, .monotonic),
    }
}
