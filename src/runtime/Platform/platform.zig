const std = @import("std");
const core = @import("core");

const window_system_backend = @import("window_system_backend.zig");
const graphics_backend = @import("graphics_backend.zig");
const PresentBackend = @import("PresentBackend.zig");

const WindowSystemBackend = window_system_backend.WindowSystemBackend;
const GraphicsBackend = graphics_backend.GraphicsBackend;

const WindowSystem = core.WindowSystem;
const Graphics = core.Graphics;

const Capabilities = core.PlatformCapabilities;

pub fn Platform(comptime caps: Capabilities) type {
    const Impl = GenImpl(caps);

    return struct {
        const Self = @This();

        impl: Impl,
        pub const GfxBackend = GraphicsBackend(caps.gfxConfig());

        pub fn init(allocator: std.mem.Allocator) !Self {
            var platform = Self{
                .impl = undefined,
            };

            if (caps.window_system) {
                platform.impl.window_system = try WindowSystemBackend.init(.glfw, allocator);
            }

            if (caps.graphics) {
                if (caps.present) {
                    if (!caps.window_system) {
                        @compileError("Presentation requires a window system to provide graphics presentation support.");
                    }
                    platform.impl.graphics = try GfxBackend.initWithPresentSupport(
                        .vulkan,
                        allocator,
                        platform.impl.window_system.presentSupport(.vulkan),
                    );
                } else {
                    platform.impl.graphics = try GfxBackend.init(.vulkan, allocator);
                }
            }

            return platform;
        }

        pub fn deinit(self: *Self) void {
            if (caps.graphics) {
                self.impl.graphics.deinit();
            }

            if (caps.window_system) {
                self.impl.window_system.deinit();
            }
        }

        pub fn windowSystemBackend(self: *Self) *WindowSystemBackend {
            if (!caps.window_system) {
                @compileError("Window system backend is not enabled in the platform capabilities.");
            }
            return &self.impl.window_system;
        }

        pub fn graphcisBackend(self: *Self) *GfxBackend {
            if (!caps.graphics) {
                @compileError("Graphics backend is not enabled in the platform capabilities.");
            }
            return &self.impl.graphics;
        }

        pub fn context(self: *Self, allocator: std.mem.Allocator, io: std.Io, controls: *core.RuntimeControls) core.RuntimeContext(caps) {
            var ctx: core.RuntimeContext(caps) = undefined;
            ctx.allocator = allocator;
            ctx.io = io;
            ctx.controls = controls;
            if (caps.window_system) {
                ctx.services.window_system = self.impl.window_system.context();
            }
            if (caps.graphics) {
                ctx.services.graphics = self.impl.graphics.graphicsContext();
            }
            if (caps.present) {
                ctx.services.present = self.presentContext();
            }
            return ctx;
        }

        fn presentContext(self: *Self) core.Presentation {
            if (!caps.graphics or !caps.present or !caps.window_system) {
                @compileError("Present context requires graphics, present, and window system capabilities.");
            }
            return core.Presentation{
                .ctx = self,
                .vtab = &present_ctx_vtab,
            };
        }

        const present_ctx_vtab = core.Presentation.VTab{
            .createPresentSurfaceForWindow = &createPresentSurfaceForWindow,
            .destroyPresentSurface = &destroyPresentSurface,
        };

        fn createPresentSurfaceForWindow(
            ctx: *anyopaque,
            window_handle: core.WindowSystem.WindowHandle,
            surface_handle: Graphics.SurfaceHandle,
        ) anyerror!void {
            if (!caps.graphics or !caps.present or !caps.window_system) {
                @compileError("Present surface creation requires graphics, present, and window system capabilities.");
            }
            const platform: *Self = @ptrCast(@alignCast(ctx));
            try PresentBackend.createSurfaceForWindow(
                caps.gfxConfig(),
                platform.windowSystemBackend(),
                platform.graphcisBackend(),
                window_handle,
                surface_handle,
            );
        }

        fn destroyPresentSurface(ctx: *anyopaque, surface_handle: Graphics.SurfaceHandle) void {
            if (!caps.graphics or !caps.present) {
                @compileError("Present surface destruction requires graphics and present capabilities.");
            }
            const platform: *Self = @ptrCast(@alignCast(ctx));
            PresentBackend.destroySurface(
                caps.gfxConfig(),
                platform.graphcisBackend(),
                surface_handle,
            );
        }
    };
}

fn GenImpl(comptime caps: Capabilities) type {
    var field_count: comptime_int = 0;
    if (caps.window_system) field_count += 1;
    if (caps.graphics) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    //@compileLog(std.fmt.comptimePrint("field_count: {}\n", .{field_count}));

    const field_attribs: [field_count]std.builtin.Type.StructField.Attributes = [_]std.builtin.Type.StructField.Attributes{.{}} ** field_count;

    if (caps.window_system) {
        field_names.appendBounded("window_system") catch unreachable;
        field_types.appendBounded(WindowSystemBackend) catch unreachable;
    }

    if (caps.graphics) {
        field_names.appendBounded("graphics") catch unreachable;
        field_types.appendBounded(GraphicsBackend(caps.gfxConfig())) catch unreachable;
    }

    return @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );
}

fn GenContextImpl(comptime caps: Capabilities) type {
    var field_count: comptime_int = 0;
    if (caps.window_system) field_count += 1;
    if (caps.graphics) field_count += 1;

    var field_names_buffer: [field_count][]const u8 = undefined;
    var field_names = std.ArrayList([]const u8).initBuffer(&field_names_buffer);
    var field_types_buffer: [field_count]type = undefined;
    var field_types = std.ArrayList(type).initBuffer(&field_types_buffer);

    const field_attribs = comptime [_]std.builtin.Type.StructField.Attributes{} ** field_count;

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
            field_types.appendBounded(core.Presentation) catch unreachable;
    }

    return @Struct(
        .auto,
        null,
        &field_names_buffer,
        &field_types_buffer,
        &field_attribs,
    );
}
