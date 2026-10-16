const std = @import("std");
const builtin = @import("builtin");

const core = @import("core");
const config = @import("config");

const Frame = core.rendering.Frame;
const WindowSystem = core.WindowSystem;
const Gpu = core.Gpu;
const Input = core.Input;
const Assets = core.Assets;
const Presentation = @import("Presentation.zig");
const paths = @import("paths.zig");

pub const Config = config.Config;

/// What a program declares to the runtime — `app_desc` in its root: the type whose `on*` methods
/// `reflect` adapts, the platform it needs, and its update step.
pub const Desc = struct {
    application: type,
    config: Config,
    /// How long one `onUpdate` step is. The app's choice — an applet's physics is tuned to its step —
    /// which the runtime used to fix at 60 Hz with no way to say otherwise. Built from nanoseconds:
    /// `fromSeconds(1 / 60)` is `0`, both operands being comptime integers (root `CLAUDE.md`).
    fixed_time_step: std.Io.Duration = .fromNanoseconds(@divTrunc(std.time.ns_per_s, 60)),
};

pub const RuntimeControls = struct {
    quit_requested: bool = false,
};

pub fn CreateFn(comptime config_value: Config) type {
    return fn (*RuntimeContext(config_value)) anyerror!*anyopaque;
}
pub const DestroyFn = fn (*anyopaque, std.mem.Allocator) void;
pub const UpdateFn = fn (*anyopaque, std.Io.Duration) anyerror!void;
pub const RenderFn = fn (*anyopaque, Frame) anyerror!void;
pub const EventFn = fn (*anyopaque, WindowSystem.Event) anyerror!void;

pub fn Application(comptime cfg: Config) type {
    return struct {
        create: *const CreateFn(cfg),
        destroy: *const DestroyFn,
        update: *const UpdateFn,
        on_event: if (cfg.window_system != null) ?*const EventFn else void,
        on_render: if (cfg.enableRendering()) ?*const RenderFn else void,
    };
}

pub fn RuntimeContext(comptime config_value: Config) type {
    return struct {
        io: std.Io,
        allocator: std.mem.Allocator,
        controls: *RuntimeControls,
        services: RuntimeServices(config_value),

        const Self = @This();

        pub fn quit(self: *Self) void {
            self.controls.quit_requested = true;
        }

        pub fn windowSystem(self: *const Self) WindowSystem.Context {
            if (config_value.window_system == null) {
                @compileError("Window system context is not enabled in the configuration.");
            }
            return self.services.window_system;
        }

        pub fn gpu(self: *Self) Gpu.Context {
            if (config_value.gpu == null) {
                @compileError("GPU context is not enabled in the configuration.");
            }
            return self.services.gpu;
        }

        pub fn present(self: *Self) Presentation {
            if (config_value.gpu == null or comptime !config_value.gpu.?.enablePresentation()) {
                @compileError("Presentation context is not enabled in the configuration.");
            }
            return self.services.present;
        }

        /// Polled input state. Requires a window system — there is nothing to read without one.
        pub fn input(self: *const Self) Input {
            if (config_value.window_system == null) {
                @compileError("Input requires a window system to be enabled in the configuration.");
            }
            return self.services.input;
        }

        /// Where this app keeps a user's settings — Application Support on macOS, `%APPDATA%` on
        /// Windows, `$XDG_CONFIG_HOME` or `~/.config` elsewhere — as `<that>/<app>`. Caller owns it.
        ///
        /// **The runtime reads the environment; an app asks for what it needs from it.** This was
        /// `environ`, the raw process environment on the context for one caller's settings path, which
        /// also made the engine re-export `utils.paths` for it. Configuration the runtime decides from
        /// the environment (`EGG9_TRANSFER_QUEUE`, the Vulkan SDK) stays the runtime's.
        pub fn userConfigDir(self: *const Self, allocator: std.mem.Allocator, app: []const u8) ![]u8 {
            return paths.userConfigDir(allocator, builtin.os.tag, self.services.environ, app);
        }

        /// Always available — see `core.Assets`. Without a GPU, texture and atlas loads fail with
        /// `error.NeedsGpu`.
        pub fn assets(self: *Self) Assets {
            return self.services.assets;
        }
    };
}

fn RuntimeServices(comptime cfg: Config) type {
    return struct {
        window_system: if (cfg.window_system != null) WindowSystem.Context else void,
        input: if (cfg.window_system != null) Input else void,
        gpu: if (cfg.gpu != null) Gpu.Context else void,
        present: if (cfg.enablePresentation()) Presentation else void,
        assets: Assets,
        environ: *const std.process.Environ.Map,
    };
}
