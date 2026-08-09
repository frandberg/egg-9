const std = @import("std");
const layer_manager = @import("layer_manager.zig");
const engine = @import("engine");
const platform = @import("Platform/platform.zig");
const shutdown = @import("shutdown.zig");

pub const PlatformCapabilities = engine.PlatformCapabilities;

pub fn Runtime(comptime caps: PlatformCapabilities) type {
    caps.validate();
    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,

        layer_manager: LayerManager,
        frame_arena: std.heap.ArenaAllocator,
        root_layer_id: LayerId,

        fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        is_running: std.atomic.Value(bool) = .init(true),
        shutdown: shutdown.State = .{},

        platform: platform.Platform(caps),

        pub const genLayerDesc = engine.LayerDesc(caps).from;
        pub const LayerDesc = engine.LayerDesc(caps);
        pub const LayerId = engine.LayerId;
        pub const PlatformContext = engine.PlatformContext(caps);
        pub const CommandQueue = engine.CommandQueue(caps);
        const LayerManager = layer_manager.LayerManager(caps);

        pub const Desc = struct {
            root_layer: LayerDesc,
            fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        };

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, io: std.Io, desc: Desc) !*Self {
            var layer_mnger: LayerManager = LayerManager.init(allocator);
            errdefer layer_mnger.deinit();

            var pltfrm = platform.Platform(caps).init(allocator) catch |err| {
                layer_mnger.deinit();
                return err;
            };
            errdefer pltfrm.deinit();

            var frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer frame_arena.deinit();

            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            const root_layer_id = LayerId.next();
            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .layer_manager = layer_mnger,
                .frame_arena = frame_arena,
                .root_layer_id = root_layer_id,
                .fixed_time_step = desc.fixed_time_step,
                .platform = pltfrm,
            };

            errdefer runtime.deinit();

            runtime.shutdown = try shutdown.install(&runtime.is_running);

            try runtime.layer_manager.initLayer(root_layer_id, desc.root_layer, runtime.platform.context(allocator, io));
            try runtime.layer_manager.attachLayer(root_layer_id);

            return runtime;
        }

        pub fn deinit(self: *Self) void {
            const allocator = self.allocator;
            shutdown.uninstall(&self.shutdown, &self.is_running);
            if (caps.graphics) {
                self.platform.graphcisBackend().waitIdle() catch |err| {
                    std.log.err("failed to wait for graphics idle during runtime shutdown: {}", .{err});
                };
            }
            self.layer_manager.deinit();
            self.frame_arena.deinit();
            self.platform.deinit();
            allocator.destroy(self);
        }

        pub fn run(self: *Self) !void {
            while (self.is_running.load(.monotonic)) {
                const frame_start_time = std.Io.Clock.Timestamp.now(self.io, .awake);
                const frame_end_time = frame_start_time.addDuration(.{ .clock = .awake, .raw = self.fixed_time_step });

                _ = self.frame_arena.reset(.retain_capacity);
                var command_queue = CommandQueue{
                    .allocator = self.frame_arena.allocator(),
                    .commands = .empty,
                };

                if (caps.window_system) {
                    self.processEvents(&command_queue);
                }
                self.layer_manager.update(&command_queue, self.fixed_time_step);
                if (caps.renderer) {
                    try self.layer_manager.render(self.platform.graphcisBackend());
                }
                if (caps.graphics) {
                    try self.platform.graphcisBackend().submit();
                }
                if (caps.present) {
                    try self.platform.graphcisBackend().present();
                }

                self.processCommands(&command_queue);

                try frame_end_time.wait(self.io);
            }
        }

        fn processCommands(self: *Self, command_queue: *CommandQueue) void {
            for (command_queue.commands.items) |command| {
                switch (command) {
                    .quit => self.is_running.store(false, .monotonic),
                    .init_layer => |init_layer| self.layer_manager.initLayer(init_layer.id, init_layer.desc, self.platform.context(self.allocator, self.io)) catch |err| {
                        std.log.err("failed to initialize layer: {}", .{err});
                    },
                    .deinit_layer => |layer_id| self.layer_manager.deinitLayer(layer_id),
                    .attach_layer => |layer_id| self.layer_manager.attachLayer(layer_id) catch |err| {
                        std.log.err("failed to attach layer {f}: {}", .{ layer_id, err });
                    },
                    .detach_layer => |layer_id| self.layer_manager.detachLayer(layer_id),
                }
            }
        }

        fn processEvents(self: *Self, command_queue: *CommandQueue) void {
            const events = self.platform.windowSystemBackend().pollEvents(self.allocator);
            defer self.allocator.free(events);
            for (events) |event| {
                self.layer_manager.dispatchEvent(command_queue, event);
            }
        }
    };
}
