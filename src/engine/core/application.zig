const std = @import("std");

const commands = @import("commands.zig");
const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const Presentation = @import("../presentation/Presentation.zig");
const Asset = @import("../asset/root.zig");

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

    pub fn assetConfig(self: PlatformCapabilities) Asset.Config {
        return .{
            .graphics = self.graphics,
        };
    }
};

pub fn InitFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, PlatformContext(caps)) anyerror!void;
}
pub fn DeinitFn(comptime caps: PlatformCapabilities) type {
    _ = caps;
    return fn (*anyopaque) void;
}
pub fn OnUpdateFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandQueue(caps), std.Io.Duration) anyerror!void;
}
pub const OnRenderFn = fn (*anyopaque, Renderer) anyerror!void;
pub fn OnEventFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandQueue(caps), WindowSystem.Event) anyerror!bool;
}

pub fn ApplicationDesc(comptime caps: PlatformCapabilities) type {
    return struct {
        size: usize,
        alignment: std.mem.Alignment,
        callbacks: Callbacks,

        const Self = @This();

        pub const Callbacks = GenCallbacks(caps);

        pub fn from(comptime Application: type) Self {
            const Thunks = GenThunks(Application);

            return .{
                .size = @sizeOf(Application),
                .alignment = .fromByteUnits(@alignOf(Application)),
                .callbacks = .{
                    .init = if (@hasDecl(Application, "onInit")) &Thunks.init else null,
                    .deinit = if (@hasDecl(Application, "onDeinit")) &Thunks.deinit else null,
                    .on_update = if (@hasDecl(Application, "onUpdate")) &Thunks.onUpdate else null,
                    .additional_capabilities = additionalCapabilities(Application, Thunks),
                },
            };
        }

        fn additionalCapabilities(comptime Application: type, comptime Thunks: type) Callbacks.AdditionalCapabilities {
            var callbacks: Callbacks.AdditionalCapabilities = undefined;

            if (caps.window_system) {
                callbacks.on_event = if (@hasDecl(Application, "onEvent")) &Thunks.onEvent else null;
            }
            if (caps.renderer) {
                callbacks.on_render = if (@hasDecl(Application, "onRender")) &Thunks.onRender else null;
            }

            return callbacks;
        }

        fn GenThunks(comptime Application: type) type {
            return struct {
                fn application(state: *anyopaque) *Application {
                    return @ptrCast(@alignCast(state));
                }

                fn init(state: *anyopaque, ctx: PlatformContext(caps)) anyerror!void {
                    try application(state).onInit(ctx);
                }

                fn deinit(state: *anyopaque) void {
                    application(state).onDeinit();
                }

                fn onUpdate(state: *anyopaque, command_queue: *commands.CommandQueue(caps), time_step: std.Io.Duration) anyerror!void {
                    try application(state).onUpdate(command_queue, time_step);
                }

                fn onRender(state: *anyopaque, renderer: Renderer) anyerror!void {
                    try application(state).onRender(renderer);
                }

                fn onEvent(state: *anyopaque, command_queue: *commands.CommandQueue(caps), event: WindowSystem.Event) anyerror!bool {
                    return try application(state).onEvent(command_queue, event);
                }
            };
        }
    };
}

pub fn PlatformContext(comptime caps: PlatformCapabilities) type {
    return struct {
        io: std.Io,
        allocator: std.mem.Allocator,
        impl: PlatformContextImpl(caps),

        const Self = @This();

        pub fn windowSystem(self: *const Self) WindowSystem.Context {
            if (!caps.window_system) {
                @compileError("Window system context is not enabled in the platform capabilities.");
            }
            return self.impl.window_system;
        }

        pub fn graphics(self: *Self) Graphics.Context {
            if (!caps.graphics) {
                @compileError("Graphics context is not enabled in the platform capabilities.");
            }
            return self.impl.graphics;
        }

        pub fn present(self: *Self) Presentation {
            if (!caps.present) {
                @compileError("Presentation context is not enabled in the platform capabilities.");
            }
            return self.impl.present;
        }
    };
}

fn GenCallbacks(comptime caps: PlatformCapabilities) type {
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
        field_types.appendBounded(?*const OnEventFn(caps)) catch unreachable;
    }

    if (caps.renderer) {
        field_names.appendBounded("on_render") catch unreachable;
        field_types.appendBounded(?*const OnRenderFn) catch unreachable;
    }

    const field_attribs = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    const AdditionalCapabilitiesImpl = @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );

    return struct {
        pub const AdditionalCapabilities = AdditionalCapabilitiesImpl;

        init: ?*const InitFn(caps),
        deinit: ?*const DeinitFn(caps),
        on_update: ?*const OnUpdateFn(caps),

        additional_capabilities: AdditionalCapabilities,
    };
}

fn PlatformContextImpl(comptime caps: PlatformCapabilities) type {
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
