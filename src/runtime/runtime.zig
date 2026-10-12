const std = @import("std");
const core = @import("core");
const config_module = @import("config");
const application = @import("application");
const window_system_backend = @import("Platform/window_system_backend.zig");
const gpu_backend = @import("Platform/gpu_backend.zig");
const presentation = @import("presentation.zig");
const assets = @import("assets.zig");
const AssetManager = @import("AssetManager/Manager.zig").Manager;
const shutdown = @import("shutdown.zig");
const SurfacePairs = @import("SurfacePairs.zig");
const integration = @import("Platform/integration.zig");
const InputState = core.InputState;

pub const Config = application.Config;

const WindowSystemBackend = window_system_backend.WindowSystemBackend;
const GpuBackend = gpu_backend.GpuBackend;

pub fn Runtime(comptime config: Config) type {
    config.validate();

    const ConfiguredGpuBackend = GpuBackend(config.gpu orelse core.Gpu.Config{});

    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: *const std.process.Environ.Map,

        application: Application,
        application_state: ?*anyopaque = null,
        frame_arena: std.heap.ArenaAllocator,

        fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
        is_running: std.atomic.Value(bool) = .init(true),
        controls: application.RuntimeControls,
        input_state: InputState = .{},
        shutdown: shutdown.State = .{},

        window_system: if (config.hasWindowSystem()) WindowSystemBackend else void,
        gpu: if (config.hasGpu()) ConfiguredGpuBackend else void,
        /// The Vulkan loader, held for its whole life rather than dropped at the end of `init`: it owns
        /// the dynamic library every entry point was resolved from, so it has to outlive `gpu` and
        /// be closed after it.
        gpu_bootstrap: if (config.hasGpu()) gpu_backend.Bootstrap else void,
        asset_manager: AssetManager(config),
        /// The window each surface the app created shows, so a window's resize reaches its surfaces
        /// without the app forwarding it (`SurfacePairs`).
        surfaces: if (config.enablePresentation()) SurfacePairs else void = if (config.enablePresentation()) .{} else {},

        pub const Application = application.Application(config);
        pub const RuntimeContext = application.RuntimeContext(config);

        pub const Desc = struct {
            fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
        };

        const Self = @This();

        /// **Every subsystem is built directly into `runtime`, and every `errdefer` names
        /// `runtime.<field>` rather than a local.** That is not a style choice. The backends hold their
        /// hash maps and array lists *by value*, so once a local has been copied into `runtime` the two
        /// stop sharing state: anything allocated through `runtime.gpu` — by the asset manager, or
        /// by the app inside `initApplication` — grows maps whose headers the local never sees.
        /// Unwinding through the local then frees the stale headers and leaks everything added since.
        /// That was real: a failing `onInit` leaked seven allocations made inside `ResourceManager` and
        /// `TransferContext`.
        ///
        /// Which is also why the pieces cannot simply be built as locals and assigned at the end: an
        /// `errdefer` cannot be cancelled, so a second set naming `runtime` would double-free whatever
        /// the first set had already released.
        pub fn init(comptime App: type, allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, desc: Desc) !*Self {
            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            const window_system_api: ?config_module.WindowSystemApi = if (config.window_system) |ws| std.meta.activeTag(ws) else null;
            const gpu_api: ?config_module.GpuApi = if (config.gpu) |gfx| std.meta.activeTag(gfx.backend) else null;

            // Everything that owns nothing yet, so the fields below can be filled in place. `is_running`
            // in particular has to hold its initial value before `shutdown.install` takes its address —
            // that call used to happen first, against uninitialized memory, and was then overwritten by
            // this assignment.
            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .environ = environ,
                .application = application.reflect.applicationFor(config, App),
                .application_state = null,
                .frame_arena = undefined,
                .fixed_time_step = desc.fixed_time_step,
                .controls = .{},
                .window_system = undefined,
                .gpu = undefined,
                .gpu_bootstrap = undefined,
                .asset_manager = undefined,
                .shutdown = .{},
            };

            runtime.frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer runtime.frame_arena.deinit();

            // The GPU library, then the window system told where it is, then the window system, then
            // the GPU backend presenting through it. The order is forced twice over: GLFW reads the
            // Vulkan loader as an *init* hint, so it must be handed over before the window system
            // starts — afterwards it is ignored, and GLFW opens `libvulkan` itself, which a macOS dist
            // bundle (MoltenVK only) does not have; and the GPU backend needs the window system's
            // instance extensions, which it can name only once started.
            if (comptime config.hasGpu()) {
                // The loader outlives the backend built on it: it owns the dynamic library every Vulkan
                // entry point was resolved from, so it is stored and closed last rather than dropped here.
                runtime.gpu_bootstrap = try gpu_backend.Bootstrap.init(gpu_api.?, allocator, environ);
            }
            errdefer if (comptime config.hasGpu()) runtime.gpu_bootstrap.deinit();

            if (comptime config.hasGpu() and config.hasWindowSystem()) {
                integration.connectLoader(&runtime.gpu_bootstrap, window_system_api.?);
            }
            if (comptime config.hasWindowSystem()) {
                runtime.window_system = try WindowSystemBackend.init(allocator, window_system_api.?);
            }
            errdefer if (comptime config.hasWindowSystem()) runtime.window_system.deinit();

            if (comptime config.hasGpu()) {
                const window_system: ?*WindowSystemBackend = if (comptime config.hasWindowSystem()) &runtime.window_system else null;
                runtime.gpu = try ConfiguredGpuBackend.init(allocator, runtime.gpu_bootstrap, window_system, environ);
            }
            errdefer if (comptime config.hasGpu()) runtime.gpu.deinit();

            runtime.shutdown = try shutdown.install(&runtime.is_running);
            errdefer shutdown.uninstall(&runtime.shutdown, &runtime.is_running);

            {
                const asset_root = try assets.rootPath(allocator, io);
                defer allocator.free(asset_root);
                runtime.asset_manager = try AssetManager(config).init(
                    allocator,
                    io,
                    if (comptime config.hasGpu()) runtime.gpu.gpuContext() else {},
                    asset_root,
                );
            }
            errdefer runtime.asset_manager.deinit();

            // The app submits nothing during `onInit`, but it does create GPU resources, and the
            // unwinding below destroys the device. Matching `deinit`'s wait costs one stall on a path
            // that is about to abort anyway.
            errdefer if (comptime config.hasGpu()) {
                runtime.gpuBackend().waitIdle() catch |err| {
                    std.log.err("failed to wait for gpu idle while unwinding runtime init: {}", .{err});
                };
            };

            try runtime.initApplication();

            return runtime;
        }

        pub fn deinit(self: *Self) void {
            if (config.gpu != null) {
                self.gpuBackend().waitIdle() catch |err| {
                    std.log.err("failed to wait for gpu idle during runtime shutdown: {}", .{err});
                };
            }
            self.deinitApplication();
            if (comptime config.enablePresentation()) self.surfaces.deinit(self.allocator);
            self.asset_manager.deinit();
            shutdown.uninstall(&self.shutdown, &self.is_running);
            self.frame_arena.deinit();
            // The reverse of `init`: the backend, the window system that was handed the library, then
            // the library — closing it while any Vulkan function pointer resolved from it is still
            // reachable would be a use-after-unload.
            if (config.gpu != null) self.gpu.deinit();
            if (config.window_system != null) self.window_system.deinit();
            if (config.gpu != null) self.gpu_bootstrap.deinit();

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
                if (config.gpu != null and comptime config.gpu.?.enableRendering()) {
                    try self.renderApplication();
                }
                if (config.gpu != null) {
                    // Backstop, not a dependency: uploads submit on their own schedule, but without
                    // this a staged upload with no explicit flush would sit unsubmitted forever.
                    // It bounds latency; it does not make the frame wait for anything.
                    try self.gpuBackend().flushUploads();
                    try self.gpuBackend().submit();
                }
                if (config.gpu != null and comptime config.gpu.?.enablePresentation()) {
                    try self.gpuBackend().present();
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
                if (comptime config.enablePresentation()) self.resizeSurfaces(event);
                self.dispatchEvent(event);
            }
        }

        /// A window's surfaces follow its size before the app hears of the resize — so a renderer
        /// sizing itself from its output sees the new size, and no app has to remember to forward it.
        /// The swapchain would mostly notice on its own (`OutOfDateKHR`); on Wayland it cannot, since
        /// the surface has nothing to go on but the size it was last told.
        fn resizeSurfaces(self: *Self, event: core.WindowSystem.Event) void {
            const resized = switch (event) {
                .window_resized => |resized| resized,
                else => return,
            };
            var surfaces = self.surfaces.of(resized.window);
            while (surfaces.next()) |surface| self.gpuBackend().resizeSurface(surface, resized.size) catch |err| {
                std.log.err("resizing {f}: {t}", .{ surface, err });
            };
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
            if (config.gpu == null or !comptime config.gpu.?.enableRendering()) {
                @compileError("Application rendering is not enabled in the configuration.");
            }
            const state = self.application_state orelse return;
            const frame = try self.gpuBackend().beginRendering();
            if (self.application.on_render) |on_render| {
                on_render(state, frame) catch |err| {
                    std.log.err("application render failed: {}", .{err});
                };
            }
            try self.gpuBackend().endRendering();
        }

        fn dispatchEvent(self: *Self, event: core.WindowSystem.Event) void {
            if (config.window_system == null) {
                @compileError("Window system events are not enabled in the configuration.");
            }
            const state = self.application_state orelse return;
            if (self.application.on_event) |on_event| {
                on_event(state, event) catch |err| std.log.err("application event failed: {}", .{err});
            }
        }

        fn context(self: *Self) RuntimeContext {
            var ctx: RuntimeContext = undefined;
            ctx.allocator = self.allocator;
            ctx.io = self.io;
            ctx.services.environ = self.environ;
            ctx.controls = &self.controls;
            if (config.window_system != null) {
                ctx.services.window_system = self.window_system.context();
                ctx.services.input = self.input_state.input();
            }
            if (config.gpu != null) {
                ctx.services.gpu = self.gpu.gpuContext();
            }
            if (config.gpu != null and comptime config.gpu.?.enablePresentation()) {
                ctx.services.present = presentation.create(Self, config, self);
            }
            ctx.services.assets = self.asset_manager.assets();
            ctx.services.asset_edits = self.asset_manager.assetEdits();
            return ctx;
        }

        fn windowSystemBackend(self: *Self) *WindowSystemBackend {
            if (config.window_system == null) {
                @compileError("Window system backend is not enabled in the configuration.");
            }
            return &self.window_system;
        }

        fn gpuBackend(self: *Self) *ConfiguredGpuBackend {
            if (config.gpu == null) {
                @compileError("Gpu backend is not enabled in the configuration.");
            }
            return &self.gpu;
        }
    };
}

comptime {
    // A headless build must still instantiate the runtime. `ConfiguredGpuBackend` is resolved from
    // `config.gpu orelse <fallback>`, and that fallback literal is only ever type-checked when
    // `config.gpu` is null — which no app in this tree does, so it silently rotted (it named
    // `enable_renderer` for a field called `enable_rendering`). Instantiating `Runtime` here
    // evaluates the generic's body, so this is a real check rather than a comment.
    //
    // Same purpose as the guard in `AssetManager/Manager.zig`, which force-analyses its own
    // headless paths.
    _ = Runtime(.{});
}
