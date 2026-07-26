const std = @import("std");
const engine = @import("engine");
const utils = @import("utils");

const Application = engine.Application;
const Event = engine.WindowSystem.Event;
const Renderer = engine.Renderer;
const CommandQueue = @import("CommandQueue.zig");

const Platform = @import("Platform.zig");
const GfxBackend = Platform.GraphicsBackend;

const log = std.log.scoped(.layer_stack);
const LayerId = engine.LayerId;
const LayerInfo = engine.LayerInfo;
const LayerCallbacks = engine.LayerCallbacks;

const assert = utils.assert;
const LayerManager = @This();

const LayerInstance = struct {
    id: LayerId,
    info: LayerInfo,
    state: *anyopaque,
};

allocator: std.mem.Allocator,

layers: std.MultiArrayList(LayerInstance),
stack: std.ArrayList(LayerId),

pub fn init(allocator: std.mem.Allocator) LayerManager {
    return .{
        .allocator = allocator,
        .layers = .empty,
        .stack = .empty,
    };
}

pub fn deinit(self: *LayerManager, cmd_queue: *CommandQueue) void {
    for (0..self.stack.items.len) |i| {
        const instance = self.layers.get(self.stack.items.len - 1 - i);
        self.detachLayer(instance.id, cmd_queue);
    }
    self.stack.deinit(self.allocator);

    for (self.layers.items(.id)) |id| {
        self.deinitLayer(id, cmd_queue);
    }
    self.layers.deinit(self.allocator);
}

pub fn initLayer(self: *LayerManager, io: std.Io, allocator: std.mem.Allocator, info: LayerInfo, cmd_queue: *CommandQueue, platform_ctx: engine.PlatformContext) !void {
    const state = self.allocator.rawAlloc(info.size, info.alignment, @returnAddress()) orelse return error.OutOfMemory;
    errdefer self.allocator.rawFree(state[0..info.size], info.alignment, @returnAddress());

    const layer_id = LayerId.next();

    const instance = LayerInstance{
        .id = layer_id,
        .info = info,
        .state = @ptrCast(state),
    };

    try self.layers.append(self.allocator, instance);
    errdefer _ = self.layers.pop();

    var cmd_buffer = cmd_queue.initCommandBuffer();
    var init_ctx = engine.LayerInitContext{
        .io = io,
        .allocator = allocator,
        .cmd_buffer = &cmd_buffer,
        .platform = platform_ctx,
    };
    try info.callbacks.on_init(instance.state, layer_id, &init_ctx);
    cmd_queue.submitCommandBuffer(&cmd_buffer);
}

pub fn deinitLayer(self: *LayerManager, layer_id: LayerId, cmd_queue: *CommandQueue) void {
    const index = self.getIndex(layer_id);
    const instance = self.layers.get(index);
    self.layers.swapRemove(index);

    var cmd_buffer = cmd_queue.initCommandBuffer();
    instance.info.callbacks.on_deinit(instance.state, &cmd_buffer);
    cmd_queue.submitCommandBuffer(&cmd_buffer);

    self.allocator.rawFree(@as([*]u8, @ptrCast(instance.state))[0..instance.info.size], instance.info.alignment, @returnAddress());
}

pub fn attachLayer(self: *LayerManager, layer_id: LayerId, cmd_queue: *CommandQueue) !void {
    const instance = self.getInstance(layer_id);

    var cmd_buffer = cmd_queue.initCommandBuffer();
    try instance.info.callbacks.on_attach(instance.state, &cmd_buffer);
    cmd_queue.submitCommandBuffer(&cmd_buffer);

    try self.stack.append(self.allocator, layer_id);
}

pub fn detachLayer(self: *LayerManager, layer_id: LayerId, cmd_queue: *CommandQueue) void {
    const instance = self.getInstance(layer_id);

    var cmd_buffer = cmd_queue.initCommandBuffer();
    instance.info.callbacks.on_detach(instance.state, &cmd_buffer);
    cmd_queue.submitCommandBuffer(&cmd_buffer);

    _ = self.stack.orderedRemove(self.getStackIndex(layer_id));
}

pub fn update(self: *const LayerManager, cmd_queue: *CommandQueue, time_step: std.Io.Duration) void {
    for (self.stack.items) |layer_id| {
        const instance = self.getInstance(layer_id);

        var cmd_buffer = cmd_queue.initCommandBuffer();
        instance.info.callbacks.on_update(instance.state, &cmd_buffer, time_step) catch |err| {
            log.err("layer update failed for {f}: {}", .{ layer_id, err });
        };
        cmd_queue.submitCommandBuffer(&cmd_buffer);
    }
}

pub fn render(self: *const LayerManager, gfx_backend: *GfxBackend) !void {
    const renderer = try gfx_backend.beginRendering();
    for (self.stack.items) |layer_id| {
        const instance = self.getInstance(layer_id);
        instance.info.callbacks.on_render(instance.state, renderer) catch |err| {
            log.err("layer render failed for {f}: {}", .{ layer_id, err });
        };
    }
    gfx_backend.endRendering();
}

pub fn dispatchEvent(self: *const LayerManager, cmd_queue: *CommandQueue, event: Event) void {
    var iter = self.revIter();

    while (iter.next()) |layer_id| {
        const instance = self.getInstance(layer_id);

        var cmd_buffer = cmd_queue.initCommandBuffer();
        const consumed = instance.info.callbacks.on_event(instance.state, &cmd_buffer, event) catch |err| blk: {
            log.err("layer event failed for {f}: {}", .{ layer_id, err });
            break :blk false;
        };
        cmd_queue.submitCommandBuffer(&cmd_buffer);
        if (consumed) return;
    }
}

fn getInstance(self: *const LayerManager, layer_id: LayerId) LayerInstance {
    return self.layers.get(self.getIndex(layer_id));
}
fn getIndex(self: *const LayerManager, layer_id: LayerId) usize {
    for (self.layers.items(.id), 0..) |id, i| {
        if (id.eql(layer_id)) {
            return i;
        }
    }
    std.debug.panic("No layer with id: {f}", .{layer_id});
}

fn getStackIndex(self: *const LayerManager, layer_id: LayerId) usize {
    for (self.stack.items, 0..) |id, i| {
        if (id.eql(layer_id)) {
            return i;
        }
    }
    std.debug.panic("No stacked layer with id: {f}", .{layer_id});
}

const RevIter = struct {
    items: []const LayerId,
    index: ?usize,

    fn next(self: *RevIter) ?LayerId {
        const index = self.index orelse return null;
        if (index == 0) self.index = null;
        return self.items[index];
    }
};
fn revIter(self: *const LayerManager) RevIter {
    return .{
        .items = self.stack.items,
        .index = if (self.stack.items.len == 0) null else self.stack.items.len - 1,
    };
}
