const std = @import("std");

const engine = @import("engine");
const vulkan = @import("vulkan_api");
const glfw = @import("glfw_api");
const options = @import("options");

const Renderer = engine.Renderer;
const WindowSystem = engine.WindowSystem;
const Graphics = engine.Graphics;
const LayerManager = @import("LayerManager.zig");
const CommandQueue = @import("CommandQueue.zig");
const Platform = @import("Platform.zig");
const LayerId = engine.LayerId;
const LayerInfo = engine.LayerInfo;

const Runtime = @This();

const log = std.log.scoped(.application);

allocator: std.mem.Allocator,
io: std.Io,

app_mem: []u8,

platform: Platform,
layer_stack: LayerManager,
command_queue: CommandQueue,

fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
is_running: std.atomic.Value(bool) = .init(true),

pub fn init(io: std.Io, allocator: std.mem.Allocator, app_mem: []u8, start_layer_info: LayerInfo) !*Runtime {
    const runtime: *Runtime = try allocator.create(Runtime);

    var platform = try Platform.init(allocator, .vulkan, .glfw);
    errdefer platform.deinit();

    var command_queue = try CommandQueue.init(allocator);
    errdefer command_queue.deinit();

    var layer_stack = LayerManager.init(allocator);
    errdefer layer_stack.deinit(&command_queue);

    runtime.* = Runtime{
        .allocator = allocator,
        .io = io,
        .platform = platform,
        .command_queue = command_queue,
        .app_mem = app_mem,
        .layer_stack = layer_stack,
    };

    try runtime.layer_stack.initLayer(
        io,
        runtime.allocator,
        start_layer_info,
        &runtime.command_queue,
        runtime.platform.context(),
    );

    return runtime;
}

pub fn deinit(self: *Runtime) void {
    self.platform.gfx.waitDeviceIdle();
    self.layer_stack.deinit(&self.command_queue);
    self.processCommands() catch {};

    self.platform.deinit();

    self.command_queue.deinit();
    self.allocator.destroy(self);
}

pub fn runLoop(self: *Runtime) !void {
    var frame_allocator = std.heap.ArenaAllocator.init(self.allocator);
    defer frame_allocator.deinit();

    var frame_index: usize = 0;

    while (self.is_running.load(.monotonic) == true) : ({
        _ = frame_allocator.reset(.free_all);
        frame_index += 1;
    }) {
        const frame_start = std.Io.Clock.Timestamp.now(self.io, .awake);
        const frame_deadline = frame_start.addDuration(.{ .raw = self.fixed_time_step, .clock = frame_start.clock });

        try self.processEvents(frame_allocator.allocator());
        try self.processCommands();

        self.layer_stack.update(&self.command_queue, self.fixed_time_step);
        try self.layer_stack.render(&self.platform.gfx);

        try self.platform.gfx.submit(frame_index);

        const frame_end = std.Io.Clock.Timestamp.now(self.io, .awake);
        if (frame_end.compare(.lt, frame_deadline)) {
            try frame_end.durationTo(frame_deadline).sleep(self.io);
        }
    }
}

fn processEvents(self: *Runtime, frame_allocator: std.mem.Allocator) !void {
    const events = self.platform.ws.pollEvents(frame_allocator);

    for (events) |event| {
        self.layer_stack.dispatchEvent(&self.command_queue, event);
    }
}

fn processCommands(self: *Runtime) !void {
    for (self.command_queue.commands()) |command| {
        try self.processCommand(command);
    }
    self.command_queue.reset();
}

fn processCommand(self: *Runtime, command: engine.Application.Command) !void {
    switch (command) {
        .init_layer => |layer_info| try self.layer_stack.initLayer(
            self.io,
            self.allocator,
            layer_info,
            &self.command_queue,
            self.platform.context(),
        ),
        .deinit_layer => |layer_id| self.layer_stack.deinitLayer(
            layer_id,
            &self.command_queue,
        ),
        .attach_layer => |layer_id| try self.layer_stack.attachLayer(
            layer_id,
            &self.command_queue,
        ),
        .detach_layer => |layer_id| self.layer_stack.detachLayer(
            layer_id,
            &self.command_queue,
        ),
        .quit => self.is_running.store(false, .monotonic),
    }
}
