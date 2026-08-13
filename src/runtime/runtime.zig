const std = @import("std");
const core = @import("core");
const platform = @import("Platform/platform.zig");
const shutdown = @import("shutdown.zig");

pub const PlatformCapabilities = core.PlatformCapabilities;

pub fn Runtime(comptime caps: PlatformCapabilities) type {
    caps.validate();
    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,

        application: Application,
        application_state: ?*anyopaque = null,
        application_initialized: bool = false,
        frame_arena: std.heap.ArenaAllocator,

        fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        is_running: std.atomic.Value(bool) = .init(true),
        controls: *core.RuntimeControls,
        shutdown: shutdown.State = .{},

        platform: platform.Platform(caps),

        pub const Application = core.Application(caps);
        pub const RuntimeContext = core.RuntimeContext(caps);

        pub const Desc = struct {
            fixed_time_step: std.Io.Duration = .fromSeconds(1 / 60),
        };

        const Self = @This();

        pub fn init(comptime App: type, allocator: std.mem.Allocator, io: std.Io, desc: Desc) !*Self {
            var pltfrm = platform.Platform(caps).init(allocator) catch |err| {
                return err;
            };
            errdefer pltfrm.deinit();

            var frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer frame_arena.deinit();

            const controls = try allocator.create(core.RuntimeControls);
            errdefer allocator.destroy(controls);
            controls.* = .{};

            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .application = core.application.reflect.applicationFor(caps, App),
                .application_state = null,
                .application_initialized = false,
                .frame_arena = frame_arena,
                .fixed_time_step = desc.fixed_time_step,
                .controls = controls,
                .platform = pltfrm,
            };

            errdefer runtime.deinit();

            runtime.shutdown = try shutdown.install(&runtime.is_running);

            try runtime.initApplication();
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
            allocator.destroy(self.controls);
            self.frame_arena.deinit();
            self.platform.deinit();
            allocator.destroy(self);
        }

        pub fn run(self: *Self) !void {
            while (self.is_running.load(.monotonic)) {
                const frame_start_time = std.Io.Clock.Timestamp.now(self.io, .awake);
                const frame_end_time = frame_start_time.addDuration(.{ .clock = .awake, .raw = self.fixed_time_step });

                _ = self.frame_arena.reset(.retain_capacity);

                if (caps.window_system) {
                    self.processEvents();
                }
                self.updateApplication(self.fixed_time_step);
                if (caps.renderer) {
                    try self.renderApplication();
                }
                if (caps.graphics) {
                    try self.platform.graphcisBackend().submit();
                }
                if (caps.present) {
                    try self.platform.graphcisBackend().present();
                }

                if (self.controls.quit_requested) {
                    self.is_running.store(false, .monotonic);
                }

                try frame_end_time.wait(self.io);
            }
        }

        fn processEvents(self: *Self) void {
            const events = self.platform.windowSystemBackend().pollEvents(self.allocator);
            defer self.allocator.free(events);
            for (events) |event| {
                self.dispatchEvent(event);
            }
        }

        fn initApplication(self: *Self) !void {
            var ctx = self.context();
            self.application_state = try self.application.create(&ctx);
        }

        fn deinitApplication(self: *Self) void {
            const state = self.application_state orelse return;
            self.application.destroy(state, self.allocator);
            self.application_state = null;
        }

        fn updateApplication(self: *Self, time_step: std.Io.Duration) void {
            const state = self.application_state orelse return;
            self.application.update(state, time_step) catch |err| {
                std.log.err("application update failed: {}", .{err});
            };
        }

        fn renderApplication(self: *Self) !void {
            const state = self.application_state orelse return;
            const renderer = try self.platform.graphcisBackend().beginRendering();
            if (self.application.additional_callbacks.on_render) |on_render| {
                on_render(state, renderer) catch |err| {
                    std.log.err("application render failed: {}", .{err});
                };
            }
            try self.platform.graphcisBackend().endRendering();
        }

        fn dispatchEvent(self: *Self, event: core.WindowSystem.Event) void {
            const state = self.application_state orelse return;
            if (self.application.additional_callbacks.on_event) |on_event| {
                _ = on_event(state, event) catch |err| {
                    std.log.err("application event failed: {}", .{err});
                    return;
                };
            }
        }

        fn context(self: *Self) RuntimeContext {
            return self.platform.context(self.allocator, self.io, self.controls);
        }
    };
}
