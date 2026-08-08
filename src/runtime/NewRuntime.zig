const std = @import("std");
const layer_manager = @import("LayerManager.zig");
const command_queue = @import("command_queue.zig");
const engine = @import("engine");
const platform = @import("Platform/platform.zig");

pub const PlatformCapabilities = engine.PlatformCapabilities;
pub const CommandBuffer = engine.CommandBuffer;

pub fn Runtime(comptime caps: PlatformCapabilities) type {
    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,

        layer_manager: LayerManager,
        command_queue: CommandQueue,

        fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        is_running: std.atomic.Value(bool) = .init(true),

        platform: platform.Platform(caps),

        pub const genLayerDesc = engine.LayerDesc(caps).from;
        pub const LayerDesc = engine.LayerDesc(caps);
        pub const LayerId = engine.LayerId;
        pub const PlatformContext = engine.PlatformContext(caps);
        pub const CommandBuffer = engine.CommandBuffer(caps);
        const LayerManager = layer_manager.LayerManager(caps);
        const CommandQueue = command_queue.CommandQueue(caps);

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, io: std.Io) !*Self {
            var cmd_queue: CommandQueue = try CommandQueue.init(allocator);
            errdefer cmd_queue.deinit();

            var layer_mnger: LayerManager = LayerManager.init(allocator);
            errdefer layer_mnger.deinit(&cmd_queue);

            var pltfrm = try platform.Platform(caps).init(allocator);
            errdefer pltfrm.deinit();

            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .layer_manager = layer_mnger,
                .command_queue = cmd_queue,
                .platform = pltfrm,
            };
            return runtime;
        }

        pub fn deinit(self: *Self) void {
            const allocator = self.allocator;
            if (caps.graphics) {
                self.platform.graphcisBackend().waitIdle() catch |err| {
                    std.log.err("failed to wait for graphics idle during runtime shutdown: {}", .{err});
                };
            }
            self.layer_manager.deinit(&self.command_queue);
            self.command_queue.deinit();
            self.platform.deinit();
            allocator.destroy(self);
        }

        pub fn run(self: *Self) !void {
            while (self.is_running.load(.monotonic)) {
                const frame_start_time = std.Io.Clock.Timestamp.now(self.io, .awake);
                const frame_end_time = frame_start_time.addDuration(.{ .clock = .awake, .raw = self.fixed_time_step });

                self.processCommands();

                if (caps.window_system) {
                    self.processEvents();
                }
                if (caps.renderer) {
                    try self.layer_manager.render(self.platform.graphcisBackend());
                }
                if (caps.graphics) {
                    try self.platform.graphcisBackend().submit();
                }
                if (caps.present) {
                    try self.platform.graphcisBackend().present();
                }

                try frame_end_time.wait(self.io);
            }
        }

        pub fn initCommandBuffer(self: *Self) engine.CommandBuffer(caps) {
            return self.command_queue.initCommandBuffer();
        }

        pub fn submitCommandBuffer(self: *Self, command_buffer: *engine.CommandBuffer(caps)) void {
            self.command_queue.submitCommandBuffer(command_buffer);
        }

        fn processCommands(self: *Self) void {
            const command_count = self.command_queue.queue.items.len;
            var i: usize = 0;
            while (i < command_count) : (i += 1) {
                const command = self.command_queue.queue.items[i];
                switch (command) {
                    .quit => self.is_running.store(false, .monotonic),
                    .init_layer => |init_layer| self.layer_manager.initLayer(init_layer.id, init_layer.desc, &self.command_queue, self.platform.context(self.allocator, self.io)) catch |err| {
                        std.log.err("failed to initialize layer: {}", .{err});
                    },
                    .deinit_layer => |layer_id| self.layer_manager.deinitLayer(layer_id, &self.command_queue),
                    .attach_layer => |layer_id| self.layer_manager.attachLayer(layer_id, &self.command_queue) catch |err| {
                        std.log.err("failed to attach layer {f}: {}", .{ layer_id, err });
                    },
                    .detach_layer => |layer_id| self.layer_manager.detachLayer(layer_id, &self.command_queue),
                }
            }

            if (self.command_queue.queue.items.len > command_count) {
                const pending = self.command_queue.queue.items[command_count..];
                std.mem.copyForwards(engine.Command(caps), self.command_queue.queue.items[0..pending.len], pending);
                self.command_queue.queue.items.len = pending.len;
            } else {
                self.command_queue.queue.items.len = 0;
            }
        }

        fn processEvents(self: *Self) void {
            const events = self.platform.windowSystemBackend().pollEvents(self.allocator);
            defer self.allocator.free(events);
            for (events) |event| {
                self.layer_manager.dispatchEvent(&self.command_queue, event);
            }
        }
    };
}
