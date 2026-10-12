const std = @import("std");
const builtin = @import("builtin");
const utils = @import("utils");

const Frame = @import("../renderer/Frame.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Gpu = @import("../gpu/gpu.zig");
const Presentation = @import("../presentation/Presentation.zig");
const Input = @import("../input/Input.zig");
const Assets = @import("../assets/Assets.zig");
const AssetEdits = @import("../assets/AssetEdits.zig");
const config = @import("config");

pub const Config = config.Config;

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
            return utils.paths.userConfigDir(allocator, builtin.os.tag, self.services.environ, app);
        }

        /// Always available — see `core.Assets`. Without a GPU, texture and atlas loads fail with
        /// `error.NeedsGpu`.
        pub fn assets(self: *Self) Assets {
            return self.services.assets;
        }

        /// Changing what a loaded asset holds — a tile brush's edit. An app's, deliberately not part of
        /// `Assets`, which is what a hosted game is handed.
        pub fn assetEdits(self: *Self) AssetEdits {
            return self.services.asset_edits;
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
        asset_edits: AssetEdits,
        environ: *const std.process.Environ.Map,
    };
}
