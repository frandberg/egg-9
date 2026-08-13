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
        additional_callbacks: AdditionalCallbacks,

        pub const AdditionalCallbacks = GenAdditionalCallbacks(caps);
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

fn GenAdditionalCallbacks(comptime caps: PlatformCapabilities) type {
    caps.validate();

    var field_count: comptime_int = 0;
    if (caps.window_system) field_count += 1;
    if (caps.renderer) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    if (caps.window_system) {
        field_names.appendBounded("on_event") catch unreachable;
        field_types.appendBounded(?*const EventFn(caps)) catch unreachable;
    }

    if (caps.renderer) {
        field_names.appendBounded("on_render") catch unreachable;
        field_types.appendBounded(?*const RenderFn(caps)) catch unreachable;
    }

    const field_attribs = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    return @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );
}

fn RuntimeServices(comptime caps: PlatformCapabilities) type {
    var field_count: comptime_int = 0;
    if (caps.window_system) field_count += 1;
    if (caps.graphics) field_count += 1;
    if (caps.present) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    const field_attribs = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    if (caps.window_system) {
        field_names.appendBounded("window_system") catch unreachable;
        field_types.appendBounded(WindowSystem.Context) catch unreachable;
    }

    if (caps.graphics) {
        field_names.appendBounded("graphics") catch unreachable;
        field_types.appendBounded(Graphics.Context) catch unreachable;
    }

    if (caps.present) {
        field_names.appendBounded("present") catch unreachable;
        field_types.appendBounded(Presentation) catch unreachable;
    }

    return @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );
}
