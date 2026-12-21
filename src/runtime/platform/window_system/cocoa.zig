//! Cocoa in the runtime: its backend, and the driver AppKit's run loop calls — the program started once
//! the application has launched, a frame run each time the display link of its first canvas hands it a
//! drawable, and on a timer while no link calls, and the program stopped once it no longer runs
//! (`src/runtime/CLAUDE.md`). Cocoa presents through Metal alone, so the program's GPU is Metal's.

const std = @import("std");
const core = @import("core");
const cocoa = @import("cocoa_api");
const metal_cocoa = @import("metal_cocoa_integration");

pub const Backend = cocoa.Backend;

/// What `run` fails with: the program's start and frames, and its canvases' display links.
pub fn RunError(comptime Program: type) type {
    return Program.InitError || Program.FrameError || std.mem.Allocator.Error || error{WindowNotFound} || metal_cocoa.Error;
}

/// Runs `Program` (a `Runtime`) from start to end on this thread, the main one, inside AppKit's run
/// loop.
pub fn run(
    comptime Program: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *std.process.Environ.Map,
    args: []const [:0]const u8,
) RunError(Program)!void {
    var driver: Driver(Program) = .{ .allocator = allocator, .io = io, .environ = environ, .args = args };
    const callbacks: cocoa.application.Callbacks = .{
        .context = &driver,
        .launched = &Driver(Program).launch,
        .tick = &Driver(Program).tick,
        .quit_requested = &Driver(Program).requestQuit,
    };
    cocoa.application.run(&callbacks, Driver(Program).step_seconds);
    driver.stopLinks();
    if (driver.program) |program| program.deinit();
    if (driver.failure) |err| return err;
}

fn Driver(comptime Program: type) type {
    return struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: *std.process.Environ.Map,
        args: []const [:0]const u8,
        program: ?*Program = null,
        /// What ended the program, given back once the run loop has.
        failure: ?RunError(Program) = null,
        /// A display link per canvas, the first calling the frames: where they are called back.
        links: []Link = &.{},
        /// Whether a frame is running: a callback during one — a modal panel's run loop, opened by the
        /// app's update — runs none.
        in_frame: bool = false,
        /// Whether the run loop has been asked to end, after which no frame runs.
        stopping: bool = false,
        /// When the last frame ran, so the timer runs frames while no link calls: a window minimized
        /// or hidden, whose link stops.
        last_frame: ?std.Io.Timestamp = null,

        const Self = @This();

        const step_seconds = @as(f64, @floatFromInt(Program.time_step.toNanoseconds())) / std.time.ns_per_s;
        /// How long the timer waits for a link before it runs a frame itself.
        const link_silence_steps = 4;

        const Link = struct {
            driver: *Self,
            surface: core.Gpu.Surface.Handle,
            /// Whether this link's frames are the program's.
            drives: bool,
            callback: metal_cocoa.DisplayLink.Callback,
            link: metal_cocoa.DisplayLink = undefined,
        };

        fn from(context: *anyopaque) *Self {
            return @ptrCast(@alignCast(context));
        }

        fn launch(context: *anyopaque) void {
            const self = from(context);
            // In its windows: a headless run is the loop's (`main.zig`).
            const headless = false;
            self.program = Program.init(self.allocator, self.io, self.environ, self.args, headless) catch |err| return self.fail(err);
            self.startLinks() catch |err| return self.fail(err);
        }

        /// A link on each canvas's layer.
        fn startLinks(self: *Self) !void {
            const program = self.program.?;
            const windows = program.windows.values[0..program.windows_made];
            self.links = try self.allocator.alloc(Link, windows.len);
            for (self.links, windows, 0..) |*link, window, index| {
                link.* = .{
                    .driver = self,
                    .surface = window.surface,
                    .drives = index == 0,
                    .callback = .{ .context = link, .ready = &ready },
                };
                const layer = try metal_cocoa.layerOf(try program.window_system.nativeWindow(window.window));
                link.link = .init(layer, &link.callback);
            }
        }

        fn stopLinks(self: *Self) void {
            for (self.links) |*link| link.link.deinit();
            self.allocator.free(self.links);
            self.links = &.{};
        }

        /// A link has its layer's next drawable: the surface's for the next frame, which the first
        /// link's call runs, advanced to when the display shows it. What that frame does not draw is released after it: a drawable kept would
        /// leave its layer short, and its link silent.
        fn ready(context: *anyopaque, drawable: *metal_cocoa.DisplayLink.Drawable, shown_in: std.Io.Duration) void {
            const link: *Link = @ptrCast(@alignCast(context));
            const self = link.driver;
            if (self.in_frame or self.stopping) return;
            const program = self.program orelse return;
            program.gpu.handDrawable(link.surface, drawable) catch unreachable;
            if (!link.drives) return;
            self.runFrame(std.Io.Timestamp.now(self.io, .awake).addDuration(shown_in));
            program.gpu.dropHandedDrawables();
        }

        /// Every step: the program stopped once it no longer runs — a signal, a quit — and a frame run
        /// when no link has called for a while.
        fn tick(context: *anyopaque) void {
            const self = from(context);
            const program = self.program orelse return;
            if (!program.isRunning()) return self.stop();
            const now = std.Io.Timestamp.now(self.io, .awake);
            const silence: std.Io.Duration = .fromNanoseconds(link_silence_steps * Program.time_step.toNanoseconds());
            if (self.last_frame == null or self.last_frame.?.durationTo(now).nanoseconds > silence.nanoseconds) self.runFrame(now);
        }

        fn runFrame(self: *Self, shown_at: std.Io.Timestamp) void {
            if (self.in_frame or self.stopping) return;
            const program = self.program orelse return;
            self.in_frame = true;
            defer self.in_frame = false;
            // Never the last: the run loop counts no frames.
            _ = program.runFrame(shown_at, false) catch |err| return self.fail(err);
            self.last_frame = std.Io.Timestamp.now(self.io, .awake);
            if (!program.isRunning()) self.stop();
        }

        /// The menu's Quit and its kin, heard as the window system's own quit: what the app declared
        /// closing means decides (`Declaration.on_close`).
        fn requestQuit(context: *anyopaque) void {
            const self = from(context);
            const program = self.program orelse return self.stop();
            program.window_system.push(.window_quit);
        }

        fn fail(self: *Self, err: RunError(Program)) void {
            self.failure = err;
            self.stop();
        }

        fn stop(self: *Self) void {
            if (self.stopping) return;
            self.stopping = true;
            cocoa.application.stop();
        }
    };
}
