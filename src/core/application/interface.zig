const std = @import("std");

const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const Presentation = @import("../presentation/Presentation.zig");
const Assets = @import("../assets/Assets.zig");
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
pub const RenderFn = fn (*anyopaque, Renderer) anyerror!void;
pub const EventFn = fn (*anyopaque, WindowSystem.Event) anyerror!bool;

pub fn Application(comptime cfg: Config) type {
    return struct {
        create: *const CreateFn(cfg),
        destroy: *const DestroyFn,
        update: *const UpdateFn,
        on_event: if (cfg.window_system != null) ?*const EventFn else void,
        on_render: if (cfg.enableRenderer()) ?*const RenderFn else void,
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

        pub fn graphics(self: *Self) Graphics.Context {
            if (config_value.graphics == null) {
                @compileError("Graphics context is not enabled in the configuration.");
            }
            return self.services.graphics;
        }

        pub fn present(self: *Self) Presentation {
            if (config_value.graphics == null or comptime !config_value.graphics.?.enablePresentation()) {
                @compileError("Presentation context is not enabled in the configuration.");
            }
            return self.services.present;
        }

        pub fn assets(self: *Self) Assets {
            if (!config_value.assets) {
                @compileError("Assets are not enabled in the configuration.");
            }
            return self.services.assets;
        }
    };
}

fn RuntimeServices(comptime cfg: Config) type {
    return struct {
        window_system: if (cfg.window_system != null) WindowSystem.Context else void,
        graphics: if (cfg.graphics != null) Graphics.Context else void,
        present: if (cfg.enablePresentation()) Presentation else void,
        assets: if (cfg.assets) Assets else void,
    };
}
