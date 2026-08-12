const std = @import("std");
const engine = @import("engine");
const platform = @import("Platform/platform.zig");
const shutdown = @import("shutdown.zig");

pub const PlatformCapabilities = engine.PlatformCapabilities;

pub fn Runtime(comptime caps: PlatformCapabilities) type {
    caps.validate();
    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,

        application: Application,
        application_initialized: bool = false,
        frame_arena: std.heap.ArenaAllocator,

        fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        is_running: std.atomic.Value(bool) = .init(true),
        shutdown: shutdown.State = .{},

        platform: platform.Platform(caps),

        pub const genApplicationDesc = engine.ApplicationDesc(caps).from;
        pub const ApplicationDesc = engine.ApplicationDesc(caps);
        pub const PlatformContext = engine.PlatformContext(caps);
        pub const CommandQueue = engine.CommandQueue(caps);

        const Application = struct {
            desc: ApplicationDesc,
            state: *anyopaque,
        };

        pub const Desc = struct {
            application: ApplicationDesc,
            fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        };

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, io: std.Io, desc: Desc) !*Self {
            var pltfrm = platform.Platform(caps).init(allocator) catch |err| {
                return err;
            };
            errdefer pltfrm.deinit();

            var frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer frame_arena.deinit();

            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .application = undefined,
                .application_initialized = false,
                .frame_arena = frame_arena,
                .fixed_time_step = desc.fixed_time_step,
                .platform = pltfrm,
            };

            errdefer runtime.deinit();

            runtime.shutdown = try shutdown.install(&runtime.is_running);

            try runtime.initApplication(desc.application);
            runtime.application_initialized = true;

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
            if (self.application_initialized) {
                self.deinitApplication();
            }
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
                self.updateApplication(&command_queue, self.fixed_time_step);
                if (caps.renderer) {
                    try self.renderApplication();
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
                }
            }
        }

        fn processEvents(self: *Self, command_queue: *CommandQueue) void {
            const events = self.platform.windowSystemBackend().pollEvents(self.allocator);
            defer self.allocator.free(events);
            for (events) |event| {
                self.dispatchEvent(command_queue, event);
            }
        }

        fn initApplication(self: *Self, desc: ApplicationDesc) !void {
            const state = self.allocator.rawAlloc(desc.size, desc.alignment, @returnAddress()) orelse return error.OutOfMemory;
            errdefer self.allocator.rawFree(state[0..desc.size], desc.alignment, @returnAddress());

            self.application = .{
                .desc = desc,
                .state = @ptrCast(state),
            };

            if (desc.callbacks.init) |on_init| {
                try on_init(self.application.state, self.platform.context(self.allocator, self.io));
            }
        }

        fn deinitApplication(self: *Self) void {
            const application = self.application;

            if (application.desc.callbacks.deinit) |on_deinit| {
                on_deinit(application.state);
            }

            self.allocator.rawFree(@as([*]u8, @ptrCast(application.state))[0..application.desc.size], application.desc.alignment, @returnAddress());
        }

        fn updateApplication(self: *Self, command_queue: *CommandQueue, time_step: std.Io.Duration) void {
            if (self.application.desc.callbacks.on_update) |on_update| {
                on_update(self.application.state, command_queue, time_step) catch |err| {
                    std.log.err("application update failed: {}", .{err});
                };
            }
        }

        fn renderApplication(self: *Self) !void {
            const renderer = try self.platform.graphcisBackend().beginRendering();
            if (self.application.desc.callbacks.additional_capabilities.on_render) |on_render| {
                on_render(self.application.state, renderer) catch |err| {
                    std.log.err("application render failed: {}", .{err});
                };
            }
            try self.platform.graphcisBackend().endRendering();
        }

        fn dispatchEvent(self: *Self, command_queue: *CommandQueue, event: engine.WindowSystem.Event) void {
            if (self.application.desc.callbacks.additional_capabilities.on_event) |on_event| {
                _ = on_event(self.application.state, command_queue, event) catch |err| {
                    std.log.err("application event failed: {}", .{err});
                    return;
                };
            }
        }
    };
}
