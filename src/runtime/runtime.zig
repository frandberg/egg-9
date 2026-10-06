const std = @import("std");
const core = @import("core");
const window_system_backend = @import("Platform/window_system_backend.zig");
const graphics_backend = @import("Platform/graphics_backend.zig");
const presentation = @import("presentation.zig");
const assets = @import("assets.zig");
const AssetManager = @import("AssetManager/Manager.zig").Manager;
const shutdown = @import("shutdown.zig");
const input = @import("input.zig");
const InputState = @import("InputState.zig");

pub const Config = core.Config;

const WindowSystemBackend = window_system_backend.WindowSystemBackend;
const GraphicsBackend = graphics_backend.GraphicsBackend;

pub fn Runtime(comptime config: Config) type {
    config.validate();

    const GfxBackend = GraphicsBackend(config.graphics orelse core.Graphics.Config{
        .vulkan = .{ .enable_rendering = false, .enable_presentation = false },
    });

    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,

        application: Application,
        application_state: ?*anyopaque = null,
        frame_arena: std.heap.ArenaAllocator,

        fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
        is_running: std.atomic.Value(bool) = .init(true),
        controls: core.RuntimeControls,
        input_state: InputState = .{},
        shutdown: shutdown.State = .{},

        window_system: if (config.hasWindowSystem()) WindowSystemBackend else void,
        graphics: if (config.hasGraphics()) GfxBackend else void,
        asset_manager: AssetManager(config),

        pub const Application = core.application.Application(config);
        pub const RuntimeContext = core.RuntimeContext(config);

        pub const Desc = struct {
            fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
        };

        const Self = @This();

        pub fn init(comptime App: type, allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, desc: Desc) !*Self {
            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            const window_system_api: ?core.WindowSystemApi = if (config.window_system) |ws| std.meta.activeTag(ws) else null;
            const graphics_api: ?core.GraphicsApi = if (config.graphics) |gfx| std.meta.activeTag(gfx) else null;

            var gfx_bootstrap = if (graphics_api) |gfx_api| try graphics_backend.Bootstrap.init(gfx_api, window_system_api, allocator, environ) else void{};
            errdefer if (config.graphics != null) gfx_bootstrap.deinit();

            var window_system = if (window_system_api) |ws_api|
                try WindowSystemBackend.init(allocator, ws_api)
            else
                void{};
            errdefer if (config.window_system != null) window_system.deinit();

            var graphics = if (config.graphics != null)
                try GfxBackend.init(allocator, gfx_bootstrap, window_system_api, environ)
            else
                void{};
            errdefer if (config.graphics != null) graphics.deinit();

            var frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer frame_arena.deinit();

            const sd = try shutdown.install(&runtime.is_running);

            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .application = core.application.reflect.applicationFor(config, App),
                .application_state = null,
                .frame_arena = frame_arena,
                .fixed_time_step = desc.fixed_time_step,
                .controls = .{},
                .window_system = window_system,
                .graphics = graphics,
                .asset_manager = undefined,
                .shutdown = sd,
            };

            // After the struct is in place: `graphicsContext()` is a fat pointer into `runtime.graphics`,
            // so taking it from the local above would leave the manager pointing at a moved-from backend.
            {
                const asset_root = try assets.rootPath(allocator, io);
                defer allocator.free(asset_root);
                runtime.asset_manager = try AssetManager(config).init(
                    allocator,
                    io,
                    if (comptime config.hasGraphics()) runtime.graphics.graphicsContext() else {},
                    asset_root,
                );
            }
            errdefer runtime.asset_manager.deinit();

            try runtime.initApplication();

            return runtime;
        }

        pub fn deinit(self: *Self) void {
            if (config.graphics != null) {
                self.graphicsBackend().waitIdle() catch |err| {
                    std.log.err("failed to wait for graphics idle during runtime shutdown: {}", .{err});
                };
            }
            self.deinitApplication();
            self.asset_manager.deinit();
            shutdown.uninstall(&self.shutdown, &self.is_running);
            self.frame_arena.deinit();
            if (config.graphics != null) {
                self.graphics.deinit();
            }
            if (config.window_system != null) {
                self.window_system.deinit();
            }

            self.allocator.destroy(self);
        }

        pub fn run(self: *Self) !void {
            while (self.is_running.load(.monotonic)) {
                const frame_start_time = std.Io.Clock.Timestamp.now(self.io, .awake);
                const frame_end_time = frame_start_time.addDuration(.{ .clock = .awake, .raw = self.fixed_time_step });

                _ = self.frame_arena.reset(.retain_capacity);

                if (config.window_system != null) {
                    self.processEvents();
                }
                self.updateApplication(self.fixed_time_step);
                if (config.graphics != null and comptime config.graphics.?.enableRendering()) {
                    try self.renderApplication();
                }
                if (config.graphics != null) {
                    // Backstop, not a dependency: uploads submit on their own schedule, but without
                    // this a staged upload with no explicit flush would sit unsubmitted forever.
                    // It bounds latency; it does not make the frame wait for anything.
                    try self.graphicsBackend().flushUploads();
                    try self.graphicsBackend().submit();
                }
                if (config.graphics != null and comptime config.graphics.?.enablePresentation()) {
                    try self.graphicsBackend().present();
                }

                if (self.controls.quit_requested) {
                    self.is_running.store(false, .monotonic);
                }

                try frame_end_time.wait(self.io);
            }
        }

        fn processEvents(self: *Self) void {
            // Before draining, not after: the per-frame parts of the input state have to describe
            // the frame the app is about to run. Clearing afterwards makes every edge query and
            // delta read a frame late, which presents as input lag.
            self.input_state.beginFrame();

            // From the frame arena, which was just reset — input makes this path busy enough that
            // a per-frame alloc/free through the general allocator is not worth it.
            const events = self.windowSystemBackend().pollEvents(self.frame_arena.allocator());
            for (events) |event| {
                self.input_state.apply(event);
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
            if (config.graphics == null or !comptime config.graphics.?.enableRendering()) {
                @compileError("Application rendering is not enabled in the configuration.");
            }
            const state = self.application_state orelse return;
            const frame = try self.graphicsBackend().beginRendering();
            if (self.application.on_render) |on_render| {
                on_render(state, frame) catch |err| {
                    std.log.err("application render failed: {}", .{err});
                };
            }
            try self.graphicsBackend().endRendering();
        }

        fn dispatchEvent(self: *Self, event: core.WindowSystem.Event) void {
            if (config.window_system == null) {
                @compileError("Window system events are not enabled in the configuration.");
            }
            const state = self.application_state orelse return;
            if (self.application.on_event) |on_event| {
                _ = on_event(state, event) catch |err| {
                    std.log.err("application event failed: {}", .{err});
                    return;
                };
            }
        }

        fn context(self: *Self) RuntimeContext {
            var ctx: RuntimeContext = undefined;
            ctx.allocator = self.allocator;
            ctx.io = self.io;
            ctx.controls = &self.controls;
            if (config.window_system != null) {
                ctx.services.window_system = self.window_system.context();
                ctx.services.input = input.create(Self, config, self);
            }
            if (config.graphics != null) {
                ctx.services.graphics = self.graphics.graphicsContext();
            }
            if (config.graphics != null and comptime config.graphics.?.enablePresentation()) {
                ctx.services.present = presentation.create(Self, config, self);
            }
            ctx.services.assets = assets.create(Self, config, self);
            return ctx;
        }

        fn windowSystemBackend(self: *Self) *WindowSystemBackend {
            if (config.window_system == null) {
                @compileError("Window system backend is not enabled in the configuration.");
            }
            return &self.window_system;
        }

        fn graphicsBackend(self: *Self) *GfxBackend {
            if (config.graphics == null) {
                @compileError("Graphics backend is not enabled in the configuration.");
            }
            return &self.graphics;
        }
    };
}

comptime {
    // A headless build must still instantiate the runtime. `GfxBackend` is resolved from
    // `config.graphics orelse <fallback>`, and that fallback literal is only ever type-checked when
    // `config.graphics` is null — which no app in this tree does, so it silently rotted (it named
    // `enable_renderer` for a field called `enable_rendering`). Instantiating `Runtime` here
    // evaluates the generic's body, so this is a real check rather than a comment.
    //
    // Same purpose as the guard in `AssetManager/Manager.zig`, which force-analyses its own
    // headless paths.
    _ = Runtime(.{});
}
