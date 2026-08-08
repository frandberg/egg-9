const std = @import("std");
const engine = @import("engine");
const utils = @import("utils");

const Event = engine.WindowSystem.Event;
const Renderer = engine.Renderer;
const command_queue = @import("command_queue.zig");

const graphpics_backend = @import("Platform/graphics_backend.zig");
const GraphicsBackend = graphpics_backend.GraphicsBackend;

const log = std.log.scoped(.layer_stack);
const LayerId = engine.LayerId;
const PlatformCapabilities = engine.PlatformCapabilities;

const assert = utils.assert;

pub fn LayerManager(comptime caps: PlatformCapabilities) type {
    return struct {
        const Self = @This();

        const LayerDesc = engine.LayerDesc(caps);
        const CommandQueue = command_queue.CommandQueue(caps);
        const PlatformContext = engine.PlatformContext(caps);

        const Layer = struct {
            id: LayerId,
            desc: LayerDesc,
            state: *anyopaque,
        };

        allocator: std.mem.Allocator,

        layers: std.MultiArrayList(Layer),
        stack: std.ArrayList(LayerId),

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{
                .allocator = allocator,
                .layers = .empty,
                .stack = .empty,
            };
        }

        pub fn deinit(self: *Self, cmd_queue: *CommandQueue) void {
            while (self.stack.items.len > 0) {
                const layer_id = self.stack.items[self.stack.items.len - 1];
                self.detachLayer(layer_id, cmd_queue);
            }
            self.stack.deinit(self.allocator);

            while (self.layers.len > 0) {
                const id = self.layers.get(0).id;
                self.deinitLayer(id, cmd_queue);
            }
            self.layers.deinit(self.allocator);
        }

        pub fn initLayer(self: *Self, layer_id: LayerId, desc: LayerDesc, cmd_queue: *CommandQueue, runtime_ctx: PlatformContext) !void {
            const state = self.allocator.rawAlloc(desc.size, desc.alignment, @returnAddress()) orelse return error.OutOfMemory;
            errdefer self.allocator.rawFree(state[0..desc.size], desc.alignment, @returnAddress());

            const instance = Layer{
                .id = layer_id,
                .desc = desc,
                .state = @ptrCast(state),
            };

            try self.layers.append(self.allocator, instance);
            errdefer _ = self.layers.pop();

            var cmd_buffer = cmd_queue.initCommandBuffer();
            if (desc.callbacks.init) |on_init| {
                try on_init(instance.state, layer_id, runtime_ctx);
            }
            cmd_queue.submitCommandBuffer(&cmd_buffer);
        }

        pub fn deinitLayer(self: *Self, layer_id: LayerId, cmd_queue: *CommandQueue) void {
            const index = self.getIndex(layer_id);
            const instance = self.layers.get(index);
            self.layers.swapRemove(index);

            var cmd_buffer = cmd_queue.initCommandBuffer();
            if (instance.desc.callbacks.deinit) |on_deinit| {
                on_deinit(instance.state, &cmd_buffer);
            }
            cmd_queue.submitCommandBuffer(&cmd_buffer);

            self.allocator.rawFree(@as([*]u8, @ptrCast(instance.state))[0..instance.desc.size], instance.desc.alignment, @returnAddress());
        }

        pub fn attachLayer(self: *Self, layer_id: LayerId, cmd_queue: *CommandQueue) !void {
            const instance = self.getInstance(layer_id);

            var cmd_buffer = cmd_queue.initCommandBuffer();
            if (instance.desc.callbacks.on_attach) |on_attach| {
                try on_attach(instance.state, &cmd_buffer);
            }
            cmd_queue.submitCommandBuffer(&cmd_buffer);

            try self.stack.append(self.allocator, layer_id);
        }

        pub fn detachLayer(self: *Self, layer_id: LayerId, cmd_queue: *CommandQueue) void {
            const instance = self.getInstance(layer_id);

            var cmd_buffer = cmd_queue.initCommandBuffer();
            if (instance.desc.callbacks.on_detach) |on_detach| {
                on_detach(instance.state, &cmd_buffer);
            }
            cmd_queue.submitCommandBuffer(&cmd_buffer);

            _ = self.stack.orderedRemove(self.getStackIndex(layer_id));
        }

        pub fn update(self: *const Self, cmd_queue: *CommandQueue, time_step: std.Io.Duration) void {
            for (self.stack.items) |layer_id| {
                const instance = self.getInstance(layer_id);

                var cmd_buffer = cmd_queue.initCommandBuffer();
                if (instance.desc.callbacks.on_update) |on_update| {
                    on_update(instance.state, &cmd_buffer, time_step) catch |err| {
                        log.err("layer update failed for {f}: {}", .{ layer_id, err });
                    };
                }
                cmd_queue.submitCommandBuffer(&cmd_buffer);
            }
        }

        pub fn render(self: *const Self, gfx_backend: *GraphicsBackend(caps.gfxConfig())) !void {
            const renderer = try gfx_backend.beginRendering();
            for (self.stack.items) |layer_id| {
                const instance = self.getInstance(layer_id);
                if (instance.desc.callbacks.additional_capabilities.on_render) |on_render| {
                    on_render(instance.state, renderer) catch |err| {
                        log.err("layer render failed for {f}: {}", .{ layer_id, err });
                    };
                }
            }
            try gfx_backend.endRendering();
        }

        pub fn dispatchEvent(self: *const Self, cmd_queue: *CommandQueue, event: Event) void {
            var iter = self.revIter();

            while (iter.next()) |layer_id| {
                const instance = self.getInstance(layer_id);

                var cmd_buffer = cmd_queue.initCommandBuffer();
                const consumed = if (instance.desc.callbacks.additional_capabilities.on_event) |on_event|
                    on_event(instance.state, &cmd_buffer, event) catch |err| blk: {
                        log.err("layer event failed for {f}: {}", .{ layer_id, err });
                        break :blk false;
                    }
                else
                    false;
                cmd_queue.submitCommandBuffer(&cmd_buffer);
                if (consumed) return;
            }
        }

        fn getInstance(self: *const Self, layer_id: LayerId) Layer {
            return self.layers.get(self.getIndex(layer_id));
        }
        fn getIndex(self: *const Self, layer_id: LayerId) usize {
            for (self.layers.items(.id), 0..) |id, i| {
                if (id.eql(layer_id)) {
                    return i;
                }
            }
            std.debug.panic("No layer with id: {f}", .{layer_id});
        }

        fn getStackIndex(self: *const Self, layer_id: LayerId) usize {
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
                self.index = if (index == 0) null else index - 1;
                return self.items[index];
            }
        };
        fn revIter(self: *const Self) RevIter {
            return .{
                .items = self.stack.items,
                .index = if (self.stack.items.len == 0) null else self.stack.items.len - 1,
            };
        }
    };
}
