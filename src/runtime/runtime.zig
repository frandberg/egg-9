const std = @import("std");
const core = @import("core");
const config_module = @import("config");
const application = @import("application");
const gpu_backend = @import("platform/gpu_backend.zig");
const audio_backend = @import("platform/audio_backend.zig");
const SilentOutput = @import("platform/audio/SilentOutput.zig");
const Mixer = @import("mixer").Mixer;
const install_root = @import("asset_manager/install_root.zig");
const AssetManager = @import("asset_manager/manager.zig").Manager;
const shutdown = @import("platform/shutdown.zig");
const CanvasWindow = @import("presentation/CanvasWindow.zig");
const CanvasOffscreen = @import("presentation/CanvasOffscreen.zig");
const headless_environ = @import("platform/headless.zig");
const MemoryClipboard = @import("presentation/MemoryClipboard.zig");
const FixedStep = @import("pacing/FixedStep.zig");
const Capture = @import("presentation/Capture.zig");

const WindowSystemBackend = @import("platform/window_system.zig").Backend;
const log = std.log.scoped(.runtime);

/// The program: `desc.app` run on `desc.platform`, each canvas it declared a window of `desc.windows` —
/// or, run headless, an offscreen target that window's size — started on `desc.start_scene` when it
/// declares a start scene.
/// Generic over the app as well as the platform, so it calls the app's methods directly
/// (`application.Hosted`) and makes the windows the app's canvases are. It runs one frame at a time,
/// called by the program's driver — a loop of its own (`platform/loop.zig`) or the platform's.
pub fn Runtime(comptime desc: application.Desc) type {
    comptime application.validateDesc(desc);
    const App = desc.app;
    const config = desc.platform;
    config.validate();

    const declaration = App.declaration;
    const CanvasName = application.CanvasName(declaration);
    const has_canvases = declaration.canvases.len > 0;
    const draws = @hasDecl(App, "onRender");
    // What a capture copies: the first canvas's target, as a frame the app drew presents it.
    const captures = draws and has_canvases and config.hasPresentation();
    if (has_canvases and !(config.hasWindowSystem() and config.hasPresentation())) {
        @compileError(@typeName(App) ++ " declares canvases, so the program's platform needs a window system and a GPU with presentation");
    }
    if ((declaration.gpu or draws) and !config.hasRendering()) {
        @compileError(@typeName(App) ++ " is handed the device or draws, so the program's platform needs a GPU with rendering");
    }
    if (declaration.audio and !config.hasAudio()) {
        @compileError(@typeName(App) ++ " declares audio, so the program's platform needs audio: `.audio = .{}`");
    }

    const gpu_config = config.gpu orelse config_module.GpuConfig{};
    const GpuBackend = gpu_backend.Backend(gpu_config);
    const Hosted = application.Hosted(App);

    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: *const std.process.Environ.Map,
        /// The command line after the executable's name, as the program was started; the caller's.
        args: []const [:0]const u8,

        /// The app, as the runtime runs it: with the input it reads. `null` outside `initApplication` …
        /// `deinitApplication`. On the heap, since the app is initialized where it lives.
        hosted: ?*Hosted = null,
        frame_arena: std.heap.ArenaAllocator,
        /// The app's step against the clock: how many updates each frame owes.
        fixed_step: FixedStep = .init(declaration.time_step),

        is_running: std.atomic.Value(bool) = .init(true),
        /// Whether the program runs with no window system: none started, each canvas an offscreen
        /// target (`offscreens`), the clipboard the runtime's own. Always, on a platform with none.
        headless: bool,
        /// Which frames the app draws: headless, as `EGG9_HEADLESS_DRAW` says; in windows, every one.
        draw: headless_environ.Draw = .all,
        /// The app asked to end, or closed a window with `on_close = .quit`: the loop ends after this step.
        quit_requested: bool = false,
        shutdown: shutdown.State = .{},

        window_system: if (config.hasWindowSystem()) WindowSystemBackend else void,
        gpu: if (config.hasGpu()) GpuBackend else void,
        /// What the backend opened first, before the window system starts — a library its entry points
        /// are resolved from, where it has one — held for its whole life rather than dropped at the end
        /// of `init`, so it outlives `gpu` and is closed after it.
        gpu_bootstrap: if (config.hasGpu()) gpu_backend.Bootstrap else void,
        asset_manager: AssetManager(config),
        /// The mixer the app's audio is a view of, for an app declaring audio: made before the output
        /// that renders it, freed after. Where the output and the app's `Audio` point, so it never
        /// moves while either holds it.
        mixer: if (declaration.audio) Mixer else void,
        /// What renders `mixer`: the platform's output on its audio thread, or the silent output on
        /// this one, each frame — headless, or on a machine with no output device.
        audio_output: if (declaration.audio) AudioOutput else void,
        /// Steps since the manifest was last looked at, for an app that declared `reload_assets`.
        reload_watch: u32 = 0,
        /// Each canvas the app declared: a window, and the surface made for it — the canvas the app is
        /// handed, and the pairing that keeps the surface its window's size. Where the app's canvases
        /// point, so it never moves while the app runs.
        windows: std.enums.EnumArray(CanvasName, CanvasWindow) = .initUndefined(),
        /// How many of `windows` exist — made in declaration order, so these are the first ones. What
        /// an unwind and `deinit` destroy.
        windows_made: usize = 0,
        /// Each canvas the app declared, headless: an offscreen target the size of its window. Where the
        /// app's canvases point, as `windows` is.
        offscreens: std.enums.EnumArray(CanvasName, CanvasOffscreen) = .initUndefined(),
        /// How many of `offscreens` exist, as `windows_made` counts windows.
        offscreens_made: usize = 0,
        /// The clipboard an app declaring a canvas is handed, headless: there is no window system to
        /// own the system's.
        memory_clipboard: if (has_canvases) MemoryClipboard else void,
        /// The frames written as PNGs: those the app asks for, and a run the environment asks for.
        capture: if (captures) Capture else void,

        const Self = @This();

        /// How long one of the app's steps is: what a driver paces its calls by.
        pub const time_step: std.Io.Duration = declaration.time_step;

        /// What `init` fails with: memory, the signal handler, the executable's path, the asset
        /// manifest and the app's `onInit` — and each service the platform configures starting: the
        /// GPU library and backend, the window system, a window and surface per canvas, or headless an
        /// offscreen target, and the audio output for an app declaring audio on a machine that has an
        /// output device.
        pub const InitError = std.mem.Allocator.Error || shutdown.InstallError || std.process.ExecutablePathError || AssetManager(config).ManifestError || Hosted.StartError ||
            (if (config.hasGpu()) gpu_backend.OpenError || gpu_backend.StartError(gpu_config) else error{}) ||
            (if (declaration.audio) audio_backend.InitError || audio_backend.StartError else error{}) ||
            (if (config.hasWindowSystem()) WindowSystemBackend.InitError else error{}) ||
            (if (has_canvases) core.WindowSystem.Context.Error || gpu_backend.CreateSurfaceError(gpu_config) || core.Gpu.Context.Error else error{});
        /// What `runFrame` fails with, as the platform configures them: uploads flushed, and a frame begun,
        /// ended, submitted and presented.
        pub const FrameError = (if (config.hasGpu()) GpuBackend.FlushUploadsError else error{}) ||
            (if (draws) GpuBackend.BeginRenderingError || GpuBackend.EndRenderingError || GpuBackend.SubmitError else error{}) ||
            (if (draws and config.hasPresentation()) GpuBackend.PresentError else error{});

        /// Start the program: the GPU library, the window system, the GPU backend, the mixer and the
        /// audio output for an app declaring audio, the asset manager, a window and surface per
        /// declared canvas, then the app. `headless`, no window system starts, each canvas is an
        /// offscreen target the size of its window, and audio plays through the silent output; a
        /// platform with no window system is headless whatever it says. A machine with no output device
        /// plays through the silent output too, with a warning. A failure unwinds what was made.
        pub fn init(allocator: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, args: []const [:0]const u8, headless: bool) InitError!*Self {
            // Every subsystem is built straight into `runtime`, and every `errdefer` names
            // `runtime.<field>`, never a local: the backends hold their maps by value, so a local stops
            // sharing state with `runtime` once copied, and unwinding through it leaks
            // (`src/runtime/CLAUDE.md`).
            const runtime = try allocator.create(Self);
            errdefer allocator.destroy(runtime);

            // Everything that owns nothing yet, so the fields below can be filled in place — and
            // `is_running` holds its initial value before `shutdown.install` takes its address.
            runtime.* = Self{
                .allocator = allocator,
                .io = io,
                .environ = environ,
                .args = args,
                .headless = headless or !config.hasWindowSystem(),
                .frame_arena = undefined,
                .window_system = undefined,
                .gpu = undefined,
                .gpu_bootstrap = undefined,
                .asset_manager = undefined,
                .mixer = undefined,
                .audio_output = undefined,
                .capture = undefined,
                .memory_clipboard = if (comptime has_canvases) .init(allocator) else {},
                .shutdown = .{},
            };
            errdefer if (comptime has_canvases) runtime.memory_clipboard.deinit();

            runtime.frame_arena = std.heap.ArenaAllocator.init(allocator);
            errdefer runtime.frame_arena.deinit();

            if (runtime.headless) runtime.draw = headless_environ.findDraw(environ);

            if (comptime captures) runtime.capture = try Capture.init(allocator, io, environ);
            // Nothing is copied before the app's first frame, so there is no buffer yet.
            errdefer if (comptime captures) runtime.capture.deinit(null);

            // The GPU library, then the window system told where it is, then the window system, then
            // the GPU backend presenting through it (`src/runtime/CLAUDE.md`).
            if (comptime config.hasGpu()) {
                runtime.gpu_bootstrap = try gpu_backend.open(allocator, environ);
            }
            errdefer if (comptime config.hasGpu()) runtime.gpu_bootstrap.deinit();

            // Headless, no window system starts at all: nothing of the platform's windowing is touched.
            if (comptime config.hasGpu() and config.hasWindowSystem()) {
                if (!runtime.headless) gpu_backend.connectWindowSystem(&runtime.gpu_bootstrap);
            }

            if (comptime config.hasWindowSystem()) {
                if (!runtime.headless) runtime.window_system = try WindowSystemBackend.init(allocator);
            }
            errdefer if (comptime config.hasWindowSystem()) if (!runtime.headless) runtime.window_system.deinit();

            if (comptime config.hasGpu()) {
                const window_system: ?*WindowSystemBackend = if (comptime config.hasWindowSystem()) (if (runtime.headless) null else &runtime.window_system) else null;
                runtime.gpu = try gpu_backend.start(gpu_config, allocator, runtime.gpu_bootstrap, window_system, environ);
            }
            errdefer if (comptime config.hasGpu()) runtime.gpu.deinit();

            runtime.shutdown = try shutdown.install(&runtime.is_running);
            errdefer shutdown.uninstall(&runtime.shutdown, &runtime.is_running);

            // The mixer, then the output rendering it, started: silence until the app plays. On this
            // thread, the one every call of the app's audio is made on.
            if (comptime declaration.audio) {
                runtime.mixer = try Mixer.init(allocator, config.audio.?);
            }
            errdefer if (comptime declaration.audio) runtime.mixer.deinit();
            // Headless, never a device: a run for a script, a test or an agent makes no sound.
            if (comptime declaration.audio) {
                const device = if (runtime.headless) null else try audio_backend.initOutput(.{
                    .rate = Mixer.rate,
                    .channels = Mixer.channels,
                    .render = .{ .ctx = &runtime.mixer, .call = renderMixer },
                });
                if (device == null and !runtime.headless) log.warn("no audio output device: the program's audio is silent", .{});
                runtime.audio_output = if (device) |made| .{ .device = made } else .{ .silent = .init(&runtime.mixer) };
            }
            // Stops a device first, so the mixer is freed only once no render runs.
            errdefer if (comptime declaration.audio) runtime.audio_output.deinit();
            // Started where it stays: the unit calls back through its address.
            if (comptime declaration.audio) switch (runtime.audio_output) {
                .device => |*device| try device.start(),
                .silent => {},
            };

            {
                const asset_root = try install_root.findInstallRoot(allocator, io);
                defer allocator.free(asset_root);
                runtime.asset_manager = try AssetManager(config).init(
                    allocator,
                    io,
                    if (comptime config.hasGpu()) runtime.gpu.gpuContext() else {},
                    // The mixer's, which the sounds it loads are made in: it is made first and freed last.
                    if (comptime declaration.audio) runtime.mixer.audio() else null,
                    asset_root,
                );
            }
            errdefer runtime.asset_manager.deinit();

            // The app's canvases before the app, which is handed them; destroyed after it.
            if (comptime has_canvases) {
                if (runtime.headless) try runtime.makeOffscreens() else try runtime.makeWindows();
            }
            errdefer if (comptime has_canvases) runtime.destroyCanvases();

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
            // After the app, which played into it: stopped, so no render runs from here on.
            if (comptime declaration.audio) self.audio_output.deinit();
            if (comptime captures) self.capture.deinit(self.gpu.gpuContext());
            // After the app, whose renderers drew to them; the surface before its window.
            if (comptime has_canvases) self.destroyCanvases();
            if (comptime has_canvases) self.memory_clipboard.deinit();
            self.asset_manager.deinit();
            // Once the output has stopped: it frees what it still holds, its queues drained.
            if (comptime declaration.audio) self.mixer.deinit();
            shutdown.uninstall(&self.shutdown, &self.is_running);
            self.frame_arena.deinit();
            // The reverse of `init`: the backend, the window system that was handed the library, then
            // the library — closing it while a function resolved from it is still reachable would be a
            // use-after-unload.
            if (config.gpu != null) self.gpu.deinit();
            if (config.window_system != null and !self.headless) self.window_system.deinit();
            if (config.gpu != null) self.gpu_bootstrap.deinit();

            self.allocator.destroy(self);
        }

        /// Whether the program goes on: not after a signal, a quit asked or a window closed.
        pub fn isRunning(self: *const Self) bool {
            return self.is_running.load(.monotonic);
        }

        /// One frame, as the program's driver calls it: the window system's events, the loads finished
        /// since the last and what the audio thread reported, every step the clock owes the app (`FixedStep`), uploads flushed — then the
        /// app drawn at the fraction of a step the frame is past the last, submitted and presented. The
        /// clock is advanced to `shown_at`, on the `awake` clock: when the frame is shown, where the
        /// driver knows it, else when it starts. `is_last`: the driver runs no frame after it — a
        /// headless run's last of `EGG9_HEADLESS_FRAMES` — which a run drawing only its captures
        /// (`EGG9_HEADLESS_DRAW=captures`) draws, as it draws one after which the program ends.
        /// Whether it showed: on a window, or headless on its canvases' targets, every frame the app
        /// draws. A frame drawn to no window — none has one, every one is minimized — or not drawn
        /// shows nothing, and the driver paces by the steps instead.
        pub fn runFrame(self: *Self, shown_at: std.Io.Timestamp, is_last: bool) FrameError!bool {
            _ = self.frame_arena.reset(.retain_capacity);

            // Headless, there are no events: input reaches the app only as it makes it.
            if (config.window_system != null) {
                if (!self.headless) self.processEvents();
            }
            // Loads whose work finished since the last frame reach the device here, on this thread,
            // so the update sees them ready.
            _ = self.asset_manager.finishLoads();
            // What the audio thread reported since the last frame: voices ended, sounds let go. The
            // silent output renders the time since the last frame first, on this thread.
            if (comptime declaration.audio) {
                switch (self.audio_output) {
                    .device => {},
                    .silent => |*silent| silent.advance(shown_at),
                }
                self.mixer.pump();
            }

            const steps = self.fixed_step.advance(shown_at);
            for (0..steps) |_| {
                if (self.quit_requested) break;
                if (comptime declaration.reload_assets) self.watchAssets();
                self.updateApplication();
            }
            if (config.gpu != null) {
                // Backstop, not a dependency: uploads submit on their own schedule, but without
                // this a staged upload with no explicit flush would sit unsubmitted forever.
                // It bounds latency; it does not make the frame wait for anything.
                try self.gpuBackend().flushUploads();
            }
            var shown = false;
            if (comptime draws) {
                // The run's last frame: its driver says so, or the program ends after it — the app
                // asked, or a signal came.
                const is_final = is_last or self.quit_requested or !self.isRunning();
                const drawn = if (comptime captures) self.capture.isDrawn(self.draw, is_final) else self.draw == .all or is_final;
                if (drawn) {
                    try self.renderApplication();
                    try self.gpuBackend().submit();
                    if (comptime config.hasPresentation()) shown = try self.gpuBackend().present() or self.headless;
                    if (comptime captures) self.capture.finish(self.io, self.gpu.gpuContext(), shown);
                } else if (comptime captures) {
                    // Counted as presented, so the capture run's files keep their numbers.
                    self.capture.countUndrawn();
                }
            }

            if (self.quit_requested) {
                self.is_running.store(false, .monotonic);
            }
            return shown;
        }

        /// When the next step is owed, on the `awake` clock: what a driver of its own waits for after a
        /// frame.
        pub fn nextStepTime(self: *const Self) std.Io.Clock.Timestamp {
            return self.fixed_step.nextStepTime().withClock(.awake);
        }

        /// About once a second, for an app that declared `reload_assets`: assets a build changed are
        /// read again (`Manager.reloadIfChanged`), before the update that may see the revision move.
        fn watchAssets(self: *Self) void {
            const steps_per_second = comptime @max(1, @divTrunc(std.time.ns_per_s, declaration.time_step.toNanoseconds()));
            self.reload_watch += 1;
            if (self.reload_watch < steps_per_second) return;
            self.reload_watch = 0;
            const reloaded = self.asset_manager.reloadIfChanged() catch |err| {
                log.err("assets not reloaded: {t}; tried again in a second", .{err});
                return;
            };
            if (reloaded) log.info("assets reloaded (revision {d})", .{self.asset_manager.revision});
        }

        /// Every event reaches the app (`Hosted.feed`), its input cleared after the last step's update
        /// (`Hosted.tick`) — the same point as clearing before this drain.
        fn processEvents(self: *Self) void {
            // From the frame arena, which was just reset — input makes this path busy enough that
            // a per-frame alloc/free through the general allocator is not worth it.
            const events = self.windowSystemBackend().pollEvents(self.frame_arena.allocator()) catch |err| {
                log.warn("polling events: {t}; what was queued is kept for the next frame", .{err});
                return;
            };
            for (events) |event| {
                if (comptime config.hasPresentation()) self.resizeSurfaces(event);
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
            const window_system = self.window_system.windowSystemContext();
            inline for (comptime std.enums.values(CanvasName)) |name| {
                const window = try window_system.createWindow(comptime desc.findWindow(@tagName(name)));
                errdefer window_system.destroyWindow(window);
                const surface = core.Gpu.Surface.Handle.next();
                try gpu_backend.createSurface(gpu_config, &self.gpu, &self.window_system, window, surface);
                self.windows.set(name, .{ .window_system = window_system, .window = window, .surface = surface });
                self.windows_made += 1;
            }
        }

        /// An offscreen target for each canvas the app declared, in declaration order, answering as the
        /// window the program's `desc.windows` gives it on a display of the scale `EGG9_HEADLESS_SCALE`
        /// gives (`headless.findScale`). Each is counted in `offscreens_made` as it is made, so an unwind
        /// takes exactly the ones made.
        fn makeOffscreens(self: *Self) !void {
            const scale = headless_environ.findScale(self.environ);
            inline for (comptime std.enums.values(CanvasName)) |name| {
                const size = comptime desc.findWindow(@tagName(name)).size;
                self.offscreens.set(name, try .init(self.gpu.gpuContext(), size, scale));
                self.offscreens_made += 1;
            }
        }

        /// The canvases made, last first: windows, or headless offscreen targets.
        fn destroyCanvases(self: *Self) void {
            const names = comptime std.enums.values(CanvasName);
            while (self.offscreens_made > 0) {
                self.offscreens_made -= 1;
                self.offscreens.getPtr(names[self.offscreens_made]).deinit();
            }
            self.destroyWindows();
        }

        /// The windows made, last first: each surface before its window. Destroying a surface waits for
        /// the device, since an in-flight frame may still be presenting to it.
        fn destroyWindows(self: *Self) void {
            const names = comptime std.enums.values(CanvasName);
            while (self.windows_made > 0) {
                self.windows_made -= 1;
                const made = self.windows.get(names[self.windows_made]);
                self.gpu.destroySurface(made.surface);
                self.window_system.windowSystemContext().destroyWindow(made.window);
            }
        }

        fn initApplication(self: *Self) !void {
            const hosted = try self.allocator.create(Hosted);
            errdefer self.allocator.destroy(hosted);
            try hosted.start(self.context(), if (comptime declaration.start_scene) desc.start_scene.? else {});
            self.hosted = hosted;
        }

        fn deinitApplication(self: *Self) void {
            const hosted = self.hosted orelse return;
            hosted.stop();
            self.allocator.destroy(hosted);
            self.hosted = null;
        }

        fn updateApplication(self: *Self) void {
            const hosted = self.hosted orelse return;
            const request = hosted.tick(time_step) catch |err| {
                log.err("application update failed: {}", .{err});
                return;
            };
            switch (request) {
                .none => {},
                .quit => self.quit_requested = true,
                .capture => |capture| if (comptime captures) self.capture.ask(capture) else {
                    log.warn("frame not captured to {s}: the program draws no canvas", .{capture.path});
                },
            }
        }

        fn renderApplication(self: *Self) !void {
            const hosted = self.hosted orelse return;
            const frame = try self.gpuBackend().beginRendering();
            hosted.render(frame, self.fixed_step.fraction()) catch |err| {
                log.err("application render failed: {}", .{err});
            };
            // After everything the app drew, on a command buffer vended after its own.
            if (comptime captures) {
                const first = comptime std.enums.values(CanvasName)[0];
                const target: core.rendering.RenderTarget = if (self.headless)
                    .{ .offscreen = self.offscreens.getPtr(first).target }
                else
                    .{ .surface = self.windows.getPtr(first).surface };
                self.capture.copy(self.gpu.gpuContext(), frame, target);
            }
            try self.gpuBackend().endRendering();
        }

        /// What the app is handed: the runtime's services, and each declared canvas as its window and
        /// surface (`presentation/CanvasWindow.zig`) — headless, its offscreen target
        /// (`presentation/CanvasOffscreen.zig`) — read by name. Every canvas is made by now.
        fn context(self: *Self) application.Context(declaration) {
            const names = comptime std.enums.values(CanvasName);
            std.debug.assert((if (self.headless) self.offscreens_made else self.windows_made) == names.len);
            var views: std.enums.EnumArray(CanvasName, core.WindowSystem.Canvas) = .initUndefined();
            for (names) |name| views.set(name, if (self.headless) self.offscreens.getPtr(name).canvas() else self.windows.getPtr(name).canvas());
            return .init(.{
                .allocator = self.allocator,
                .io = self.io,
                .assets = self.asset_manager.assets(),
                .environ = self.environ,
                .args = self.args,
                .device = if (comptime declaration.gpu) self.gpu.gpuContext() else null,
                .mixer = if (comptime declaration.audio) self.mixer.audio() else null,
                // Through the first canvas's window: some platforms tie the clipboard to one, and any
                // will do. Headless, the runtime's own.
                .system_clipboard = if (comptime has_canvases)
                    (if (self.headless) self.memory_clipboard.clipboard() else self.windows.getPtr(names[0]).clipboard())
                else
                    null,
                // Headless there is no window system, and no pad.
                .system_gamepads = if (comptime has_canvases)
                    (if (self.headless) core.WindowSystem.Gamepads.none else self.window_system.gamepads())
                else
                    null,
                .canvases = views,
            });
        }

        /// The output's render function: the mixer's, on the platform's audio thread.
        fn renderMixer(ctx: *anyopaque, out: []f32) void {
            const mixer: *Mixer = @ptrCast(@alignCast(ctx));
            mixer.render(out);
        }

        fn windowSystemBackend(self: *Self) *WindowSystemBackend {
            if (config.window_system == null) {
                @compileError("Window system backend is not enabled in the configuration.");
            }
            return &self.window_system;
        }

        fn gpuBackend(self: *Self) *GpuBackend {
            if (config.gpu == null) {
                @compileError("Gpu backend is not enabled in the configuration.");
            }
            return &self.gpu;
        }
    };
}

/// What renders a program's mixer (`src/runtime/CLAUDE.md`, the silent output).
const AudioOutput = union(enum) {
    /// The platform's output, rendering on its audio thread while started.
    device: audio_backend.Output,
    /// The output nothing hears, rendering on the program's thread each frame.
    silent: SilentOutput,

    /// A device's output stopped — returning once no render runs — and let go.
    fn deinit(self: *AudioOutput) void {
        switch (self.*) {
            .device => |*device| device.deinit(),
            .silent => {},
        }
    }
};

/// An app with no canvases and no device: what a headless program runs.
const Headless = struct {
    pub const declaration: application.Declaration = .{ .canvases = &.{}, .gpu = false, .audio = false, .time_step = application.hertz(60), .on_close = .quit, .reload_assets = false, .start_scene = false };
    pub fn onInit(_: *Headless, _: application.Context(declaration)) !void {}
    pub fn onDeinit(_: *Headless) void {}
    pub fn onUpdate(_: *Headless, _: core.Input, _: std.Io.Duration) !application.Request {
        return .none;
    }
};

comptime {
    // A headless program, so the no-GPU, no-window paths compile on every build though no app in the
    // tree is one: `config.gpu orelse <fallback>`'s fallback is type-checked only when `config.gpu` is
    // null. `init` is named on its own because Zig analyses a method only when something refers to it
    // — the instantiation alone leaves the headless startup, its backend branches pruned, unchecked.
    // `asset_manager/manager.zig` guards its own headless paths the same way.
    const Program = Runtime(.{ .app = Headless, .platform = .{}, .windows = &.{}, .start_scene = null });
    _ = &Program.init;
}
