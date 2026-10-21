const std = @import("std");
const core = @import("core");
const config_module = @import("config");
const application = @import("application");
const window_system_backend = @import("platform/window_system_backend.zig");
const gpu_backend = @import("platform/gpu_backend.zig");
const install_root = @import("asset_manager/install_root.zig");
const AssetManager = @import("asset_manager/manager.zig").Manager;
const shutdown = @import("platform/shutdown.zig");
const CanvasWindow = @import("presentation/CanvasWindow.zig");
const integration = @import("platform/integration.zig");

const WindowSystemBackend = window_system_backend.WindowSystemBackend;
const GpuBackend = gpu_backend.GpuBackend;
const log = std.log.scoped(.runtime);

/// The program: `desc.app` run on `desc.platform`, each canvas it declared a window of `desc.windows`.
/// Generic over the app as well as the platform, so it calls the app's methods directly
/// (`application.Hosted`) and makes the windows the app's canvases are.
pub fn Runtime(comptime desc: application.Desc) type {
    comptime application.validateDesc(desc);
    const App = desc.app;
    const config = desc.platform;
    config.validate();

    const declaration = App.declaration;
    const CanvasName = application.CanvasName(declaration);
    const has_canvases = declaration.canvases.len > 0;
    const draws = @hasDecl(App, "onRender");
    if (has_canvases and !(config.hasWindowSystem() and config.enablePresentation())) {
        @compileError(@typeName(App) ++ " declares canvases, so the program's platform needs a window system and a GPU with presentation");
    }
    if ((declaration.gpu or draws) and !config.enableRendering()) {
        @compileError(@typeName(App) ++ " is handed the device or draws, so the program's platform needs a GPU with rendering");
    }

    const ConfiguredGpuBackend = GpuBackend(config.gpu orelse config_module.GpuConfig{});
    const Hosted = application.Hosted(App);

    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: *const std.process.Environ.Map,

        /// The app, as the runtime runs it: with the input it reads. `null` outside `initApplication` …
        /// `deinitApplication`. On the heap, since the app is initialised where it lives.
        hosted: ?*Hosted = null,
        frame_arena: std.heap.ArenaAllocator,

        is_running: std.atomic.Value(bool) = .init(true),
        /// The app asked to end, or closed a window with `on_close = .quit`: the loop ends after this step.
        quit_requested: bool = false,
        shutdown: shutdown.State = .{},

        window_system: if (config.hasWindowSystem()) WindowSystemBackend else void,
        gpu: if (config.hasGpu()) ConfiguredGpuBackend else void,
        /// The Vulkan loader, held for its whole life rather than dropped at the end of `init`: it owns
        /// the dynamic library every entry point was resolved from, so it has to outlive `gpu` and
        /// be closed after it.
        gpu_bootstrap: if (config.hasGpu()) gpu_backend.Bootstrap else void,
        asset_manager: AssetManager(config),
        /// Steps since the manifest was last looked at, for an app that declared `reload_assets`.
        reload_watch: u32 = 0,
        /// Each canvas the app declared: a window, and the surface made for it — the canvas the app is
        /// handed, and the pairing that keeps the surface its window's size. Where the app's canvases
        /// point, so it never moves while the app runs.
        windows: std.enums.EnumArray(CanvasName, CanvasWindow) = .initUndefined(),
        /// How many of `windows` exist — made in declaration order, so these are the first ones. What
        /// an unwind and `deinit` destroy.
        windows_made: usize = 0,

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
        pub fn init(allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map) !*Self {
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
                .frame_arena = undefined,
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
            if (gpu_api) |api| {
                // The loader outlives the backend built on it: it owns the dynamic library every Vulkan
                // entry point was resolved from, so it is stored and closed last rather than dropped here.
                runtime.gpu_bootstrap = try gpu_backend.Bootstrap.init(api, allocator, environ);
            }
            errdefer if (comptime config.hasGpu()) runtime.gpu_bootstrap.deinit();

            if (comptime config.hasGpu() and config.hasWindowSystem()) {
                integration.connectLoader(&runtime.gpu_bootstrap, window_system_api.?);
            }

            if (window_system_api) |api| {
                runtime.window_system = try WindowSystemBackend.init(allocator, api);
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
                const asset_root = try install_root.rootPath(allocator, io);
                defer allocator.free(asset_root);
                runtime.asset_manager = try AssetManager(config).init(
                    allocator,
                    io,
                    if (comptime config.hasGpu()) runtime.gpu.gpuContext() else {},
                    asset_root,
                );
            }
            errdefer runtime.asset_manager.deinit();

            // The app's canvases before the app, which is handed them; destroyed after it.
            if (comptime has_canvases) try runtime.makeWindows();
            errdefer if (comptime has_canvases) runtime.destroyWindows();

            // The app submits nothing during `onInit`, but it does create GPU resources, and the
            // unwinding below destroys the device. Matching `deinit`'s wait costs one stall on a path
            // that is about to abort anyway.
            errdefer if (comptime config.hasGpu()) {
                runtime.gpuBackend().waitIdle() catch |err| {
                    log.err("failed to wait for gpu idle while unwinding runtime init: {}", .{err});
                };
            };

            try runtime.initApplication();

            return runtime;
        }

        pub fn deinit(self: *Self) void {
            if (config.gpu != null) {
                self.gpuBackend().waitIdle() catch |err| {
                    log.err("failed to wait for gpu idle during runtime shutdown: {}", .{err});
                };
            }
            self.deinitApplication();
            // After the app, whose renderers drew to them; the surface before its window.
            if (comptime has_canvases) self.destroyWindows();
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
                const frame_end_time = frame_start_time.addDuration(.{ .clock = .awake, .raw = declaration.time_step });

                _ = self.frame_arena.reset(.retain_capacity);

                if (config.window_system != null) {
                    self.processEvents();
                }
                if (comptime declaration.reload_assets) self.watchAssets();
                self.updateApplication(declaration.time_step);
                if (comptime draws) try self.renderApplication();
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

                if (self.quit_requested) {
                    self.is_running.store(false, .monotonic);
                }

                try frame_end_time.wait(self.io);
            }
        }

        /// About once a second, for an app that declared `reload_assets`: assets a build changed are
        /// read again (`Manager.reloadIfChanged`), before the update that may see the revision move.
        /// Polled rather than watched: a stat a second costs nothing, and file watching is a platform
        /// integration of its own on each of three platforms.
        fn watchAssets(self: *Self) void {
            const steps_per_second = comptime @max(1, @divTrunc(std.time.ns_per_s, declaration.time_step.toNanoseconds()));
            self.reload_watch += 1;
            if (self.reload_watch < steps_per_second) return;
            self.reload_watch = 0;
            if (self.asset_manager.reloadIfChanged()) log.info("assets reloaded (revision {d})", .{self.asset_manager.revision});
        }

        /// Every event reaches the app (`Hosted.feed`), its input cleared after the last step's update
        /// (`Hosted.tick`) — the same point as clearing before this drain.
        fn processEvents(self: *Self) void {
            // From the frame arena, which was just reset — input makes this path busy enough that
            // a per-frame alloc/free through the general allocator is not worth it.
            const events = self.windowSystemBackend().pollEvents(self.frame_arena.allocator());
            for (events) |event| {
                if (comptime config.enablePresentation()) self.resizeSurfaces(event);
                const hosted = self.hosted orelse continue;
                hosted.feed(event) catch |err| log.err("application event failed: {}", .{err});
                if (event == .window_quit and declaration.on_close == .quit) self.quit_requested = true;
            }
        }

        /// A window's surface follows its size before the app hears of the resize — so a renderer
        /// sizing itself from its canvas sees the new size, and no app has to remember to forward it.
        /// The swapchain would mostly notice on its own (`OutOfDateKHR`); on Wayland it cannot, since
        /// the surface has nothing to go on but the size it was last told.
        fn resizeSurfaces(self: *Self, event: core.WindowSystem.Event) void {
            const resized = switch (event) {
                .window_resized => |resized| resized,
                else => return,
            };
            for (self.windows.values[0..self.windows_made]) |made| {
                if (!made.window.eql(resized.window)) continue;
                self.gpuBackend().resizeSurface(made.surface, resized.size) catch |err| {
                    log.err("resizing {f}: {t}", .{ made.surface, err });
                };
            }
        }

        /// A window and its surface for each canvas the app declared, in declaration order, sized and
        /// titled as the program's `desc.windows` says. Each is counted in `windows_made` as it is
        /// finished, so an unwind (`destroyWindows`) takes exactly the ones made — a window whose
        /// surface failed is destroyed here, being not yet counted.
        fn makeWindows(self: *Self) !void {
            const window_system = self.window_system.context();
            inline for (comptime std.enums.values(CanvasName)) |name| {
                const window = try window_system.createWindow(comptime desc.findWindow(@tagName(name)));
                errdefer window_system.destroyWindow(window);
                const surface = core.Gpu.Surface.Handle.next();
                try integration.createSurface(&self.gpu, &self.window_system, window, surface);
                self.windows.set(name, .{ .window_system = window_system, .window = window, .surface = surface });
                self.windows_made += 1;
            }
        }

        /// The windows made, last first: each surface before its window. Destroying a surface waits for
        /// the device, since an in-flight frame may still be presenting to it.
        fn destroyWindows(self: *Self) void {
            const names = comptime std.enums.values(CanvasName);
            while (self.windows_made > 0) {
                self.windows_made -= 1;
                const made = self.windows.get(names[self.windows_made]);
                self.gpu.destroySurface(made.surface);
                self.window_system.context().destroyWindow(made.window);
            }
        }

        fn initApplication(self: *Self) !void {
            const hosted = try self.allocator.create(Hosted);
            errdefer self.allocator.destroy(hosted);
            try hosted.start(self.context());
            self.hosted = hosted;
        }

        fn deinitApplication(self: *Self) void {
            const hosted = self.hosted orelse return;
            hosted.stop();
            self.allocator.destroy(hosted);
            self.hosted = null;
        }

        fn updateApplication(self: *Self, time_step: std.Io.Duration) void {
            const hosted = self.hosted orelse return;
            const request = hosted.tick(time_step) catch |err| {
                log.err("application update failed: {}", .{err});
                return;
            };
            if (request == .quit) self.quit_requested = true;
        }

        fn renderApplication(self: *Self) !void {
            const hosted = self.hosted orelse return;
            const frame = try self.gpuBackend().beginRendering();
            hosted.render(frame) catch |err| {
                log.err("application render failed: {}", .{err});
            };
            try self.gpuBackend().endRendering();
        }

        /// What the app is handed: the runtime's services, and each declared canvas as its window and
        /// surface (`presentation/CanvasWindow.zig`), read by name. Every window is made by now.
        fn context(self: *Self) application.Context(declaration) {
            const names = comptime std.enums.values(CanvasName);
            std.debug.assert(self.windows_made == names.len);
            var views: std.enums.EnumArray(CanvasName, core.WindowSystem.Canvas) = .initUndefined();
            for (names) |name| views.set(name, self.windows.getPtr(name).canvas());
            return .init(.{
                .allocator = self.allocator,
                .io = self.io,
                .assets = self.asset_manager.assets(),
                .environ = self.environ,
                .device = if (comptime declaration.gpu) self.gpu.gpuContext() else null,
                // The first canvas's window: some platforms tie the clipboard to one, and any will do.
                .system_clipboard = if (comptime has_canvases) .{
                    .window_system = self.window_system.context(),
                    .window = self.windows.getPtr(names[0]).window,
                } else null,
                .canvases = views,
            });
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

/// An app with no canvases and no device: what a headless program runs.
const Headless = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false };
    pub fn onInit(_: *Headless, _: application.Context(declaration)) !void {}
    pub fn onDeinit(_: *Headless) void {}
    pub fn onUpdate(_: *Headless, _: core.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

comptime {
    // A headless build must still instantiate the runtime. `ConfiguredGpuBackend` is resolved from
    // `config.gpu orelse <fallback>`, and that fallback literal is only ever type-checked when
    // `config.gpu` is null — which no app in this tree does, so it silently rotted (it named
    // `enable_renderer` for a field called `enable_rendering`). Instantiating `Runtime` here
    // evaluates the generic's body, so this is a real check rather than a comment.
    //
    // **And its `init`, named on its own:** Zig analyses a method only when something refers to it,
    // so the instantiation alone checked the type's body and none of the headless startup — the
    // backend branches pruned when `config` has no GPU or window system. Checked both ways by a
    // `@compileError` planted on the headless path: it fired with this line, and not without it.
    //
    // Same purpose as the guard in `asset_manager/manager.zig`, which force-analyses its own
    // headless paths.
    const Program = Runtime(.{ .app = Headless, .platform = .{}, .windows = &.{} });
    _ = &Program.init;
}
