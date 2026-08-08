const std = @import("std");
const utils = @import("utils");

const commands = @import("commands.zig");
const Renderer = @import("../renderer/Renderer.zig");
const WindowSystem = @import("../window_system/WindowSystem.zig");
const Graphics = @import("../graphics/Graphics.zig");
const Presentation = @import("../presentation/Presentation.zig");

pub const Id = utils.DistinctInt(.layer, u32);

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

pub fn InitFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, Id, PlatformContext(caps)) anyerror!void;
}
pub fn DeinitFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandBuffer(caps)) void;
}
pub fn OnAttachFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandBuffer(caps)) anyerror!void;
}
pub fn OnDetachFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandBuffer(caps)) void;
}
pub fn OnUpdateFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandBuffer(caps), std.Io.Duration) anyerror!void;
}
pub const OnRenderFn = fn (*anyopaque, Renderer) anyerror!void;
pub fn OnEventFn(comptime caps: PlatformCapabilities) type {
    return fn (*anyopaque, *commands.CommandBuffer(caps), WindowSystem.Event) anyerror!bool;
}

pub fn LayerDesc(comptime caps: PlatformCapabilities) type {
    return struct {
        size: usize,
        alignment: std.mem.Alignment,
        callbacks: Callbacks,

        const Self = @This();

        pub const Callbacks = GenCallbacks(caps);

        pub fn from(comptime Layer: type) Self {
            const Thunks = GenThunks(Layer);

            return .{
                .size = @sizeOf(Layer),
                .alignment = .fromByteUnits(@alignOf(Layer)),
                .callbacks = .{
                    .init = if (@hasDecl(Layer, "onInit")) &Thunks.init else null,
                    .deinit = if (@hasDecl(Layer, "onDeinit")) &Thunks.deinit else null,
                    .on_attach = if (@hasDecl(Layer, "onAttach")) &Thunks.onAttach else null,
                    .on_detach = if (@hasDecl(Layer, "onDetach")) &Thunks.onDetach else null,
                    .on_update = if (@hasDecl(Layer, "onUpdate")) &Thunks.onUpdate else null,
                    .additional_capabilities = additionalCapabilities(Layer, Thunks),
                },
            };
        }

        fn additionalCapabilities(comptime Layer: type, comptime Thunks: type) Callbacks.AdditionalCapabilities {
            var callbacks: Callbacks.AdditionalCapabilities = undefined;

            if (caps.window_system) {
                callbacks.on_event = if (@hasDecl(Layer, "onEvent")) &Thunks.onEvent else null;
            }
            if (caps.renderer) {
                callbacks.on_render = if (@hasDecl(Layer, "onRender")) &Thunks.onRender else null;
            }

            return callbacks;
        }

        fn GenThunks(comptime Layer: type) type {
            return struct {
                fn layer(state: *anyopaque) *Layer {
                    return @ptrCast(@alignCast(state));
                }

                fn init(state: *anyopaque, id: Id, ctx: PlatformContext(caps)) anyerror!void {
                    try layer(state).onInit(id, ctx);
                }

                fn deinit(state: *anyopaque, cmd_buffer: *commands.CommandBuffer(caps)) void {
                    layer(state).onDeinit(cmd_buffer);
                }

                fn onAttach(state: *anyopaque, cmd_buffer: *commands.CommandBuffer(caps)) anyerror!void {
                    try layer(state).onAttach(cmd_buffer);
                }

                fn onDetach(state: *anyopaque, cmd_buffer: *commands.CommandBuffer(caps)) void {
                    layer(state).onDetach(cmd_buffer);
                }

                fn onUpdate(state: *anyopaque, cmd_buffer: *commands.CommandBuffer(caps), time_step: std.Io.Duration) anyerror!void {
                    try layer(state).onUpdate(cmd_buffer, time_step);
                }

                fn onRender(state: *anyopaque, renderer: Renderer) anyerror!void {
                    try layer(state).onRender(renderer);
                }

                fn onEvent(state: *anyopaque, cmd_buffer: *commands.CommandBuffer(caps), event: WindowSystem.Event) anyerror!bool {
                    return try layer(state).onEvent(cmd_buffer, event);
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
        on_attach: ?*const OnAttachFn(caps),
        on_detach: ?*const OnDetachFn(caps),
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
