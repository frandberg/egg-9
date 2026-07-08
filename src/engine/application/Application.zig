const std = @import("std");
const layer = @import("layer.zig");
pub const Context = @import("Context.zig");
const Renderer = @import("../renderer/Renderer.zig").Renderer;
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");

const Application = @This();

const log = std.log.scoped(.application);

allocator: std.mem.Allocator,
io: std.Io,
fixed_time_step: std.Io.Duration,

app_ctx: Context,
layer_manager: layer.Manager,

is_running: std.atomic.Value(bool) = .init(true),

pub const PlatformContext = struct {
    ws: WindowSystem.Context,
    gfx: Graphics.Context,
};

pub const Config = struct {
    fixed_time_step: std.Io.Duration = std.Io.Duration.fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
};

pub fn init(allocator: std.mem.Allocator, io: std.Io, platform: PlatformContext, config: Config) Application {
    const app_ctx = Context.init(allocator, platform.ws, platform.gfx);
    const layer_manager = layer.Manager.init(allocator);

    return .{
        .allocator = allocator,
        .io = io,
        .fixed_time_step = config.fixed_time_step,
        .app_ctx = app_ctx,
        .layer_manager = layer_manager,
    };
}

pub fn deinit(self: *Application) void {
    self.app_ctx.gfx.ctx.waitIdle() catch |err| {
        log.err("Failed to wait for graphics idle during shutdown: {}", .{err});
    };
    self.layer_manager.deinit(&self.app_ctx);
    self.app_ctx.deinit();
}

pub fn run(self: *Application) !void {
    try self.runLoop();
}

fn runLoop(self: *Application) !void {
    const fixed_time_step: f32 = @as(f32, @floatFromInt(self.fixed_time_step.toNanoseconds())) /
        @as(f32, @floatFromInt(std.time.ns_per_s));
    const fixed_step_duration: std.Io.Clock.Duration = .{
        .raw = self.fixed_time_step,
        .clock = .awake,
    };

    while (self.is_running.load(.monotonic) == true) {
        const frame_start = std.Io.Clock.Timestamp.now(self.io, .awake);
        const frame_deadline = frame_start.addDuration(fixed_step_duration);

        try self.processEvents();
        self.processCommands();

        self.layer_manager.update(&self.app_ctx, fixed_time_step);

        try self.app_ctx.gfx.ctx.beginFrame();

        var renderer = Renderer.init(self.allocator, &self.app_ctx.gfx);
        self.layer_manager.render(&renderer);
        renderer.deinit();

        try self.app_ctx.gfx.ctx.endFrame();

        const frame_end = std.Io.Clock.Timestamp.now(self.io, .awake);
        if (frame_end.compare(.lt, frame_deadline)) {
            try frame_end.durationTo(frame_deadline).sleep(self.io);
        }
    }
}

fn processEvents(self: *Application) !void {
    const events = self.app_ctx.ws.pollEvents(self.allocator);
    defer self.allocator.free(events);

    for (events) |event| {
        try self.handleEvent(event);
        self.layer_manager.dispatchEvent(&self.app_ctx, event);
    }
}

fn handleEvent(self: *Application, event: WindowSystem.Event) !void {
    switch (event) {
        .window_quit => {},
        .window_resized => |resize| {
            const surface_handle = self.app_ctx.ws.windowSurface(resize.window) orelse return;
            try self.app_ctx.gfx.ctx.resizeSurface(surface_handle, resize.size);
        },
    }
}

fn processCommands(self: *Application) void {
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
