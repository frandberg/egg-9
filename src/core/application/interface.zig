const std = @import("std");

const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const Presentation = @import("../presentation/Presentation.zig");

pub const PlatformCapabilities = struct {
    graphics: bool,
    window_system: bool,
    renderer: bool,
    present: bool,

    pub fn validate(comptime caps: PlatformCapabilities) void {
        if (!caps.graphics and caps.renderer) {
            @compileError("Graphics must be enabled to render");
        }
        if (caps.present and (!caps.graphics or !caps.window_system)) {
            @compileError("Graphics and WindowSystem must be enabled to present");
        }
    }

    pub fn gfxConfig(self: PlatformCapabilities) Graphics.Config {
        return .{
            .renderer = self.renderer,
            .present = self.present,
        };
    }
};

pub const RuntimeControls = struct {
    quit_requested: bool = false,
};

pub fn CreateFn(comptime caps: PlatformCapabilities) type {
    return fn (*RuntimeContext(caps)) anyerror!*anyopaque;
}
pub fn DestroyFn(comptime caps: PlatformCapabilities) type {
    _ = caps;
    return fn (*anyopaque, std.mem.Allocator) void;
}
pub fn UpdateFn(comptime caps: PlatformCapabilities) type {
    _ = caps;
    return fn (*anyopaque, std.Io.Duration) anyerror!void;
}
pub fn RenderFn(comptime caps: PlatformCapabilities) type {
    _ = caps;
    return fn (*anyopaque, Renderer) anyerror!void;
}
pub fn EventFn(comptime caps: PlatformCapabilities) type {
    _ = caps;
    return fn (*anyopaque, WindowSystem.Event) anyerror!bool;
}

pub fn Application(comptime caps: PlatformCapabilities) type {
    return struct {
        create: *const CreateFn(caps),
        destroy: *const DestroyFn(caps),
        update: *const UpdateFn(caps),
        on_event: if (caps.window_system) ?*const EventFn(caps) else void,
        on_render: if (caps.renderer) ?*const RenderFn(caps) else void,
    };
}

pub fn RuntimeContext(comptime caps: PlatformCapabilities) type {
    return struct {
        io: std.Io,
        allocator: std.mem.Allocator,
        controls: *RuntimeControls,
        services: RuntimeServices(caps),

        const Self = @This();

        pub fn quit(self: *Self) void {
            self.controls.quit_requested = true;
        }

        pub fn windowSystem(self: *const Self) WindowSystem.Context {
            if (!caps.window_system) {
                @compileError("Window system context is not enabled in the platform capabilities.");
            }
            return self.services.window_system;
        }

        pub fn graphics(self: *Self) Graphics.Context {
            if (!caps.graphics) {
                @compileError("Graphics context is not enabled in the platform capabilities.");
            }
            return self.services.graphics;
        }

        pub fn present(self: *Self) Presentation {
            if (!caps.present) {
                @compileError("Presentation context is not enabled in the platform capabilities.");
            }
            return self.services.present;
        }
    };
}

fn RuntimeServices(comptime caps: PlatformCapabilities) type {
    return struct {
        window_system: if (caps.window_system) WindowSystem.Context else void,
        graphics: if (caps.graphics) Graphics.Context else void,
        present: if (caps.present) Presentation else void,
    };
}
