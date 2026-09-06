const core = @import("core");

const window_system_backend = @import("Platform/window_system_backend.zig");

pub fn create(comptime Runtime: type, comptime caps: core.PlatformCapabilities, runtime: *Runtime) core.Presentation {
    if (!caps.graphics or !caps.present or !caps.window_system) {
        @compileError("Presentation requires graphics, present, and window system capabilities.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime, caps).vtab,
    };
}

pub fn windowSystemApi(comptime caps: core.PlatformCapabilities) ?window_system_backend.Api {
    if (!caps.present) return null;

    if (!caps.window_system) {
        @compileError("Presentation requires a window system to provide graphics presentation support.");
    }
    return .glfw;
}

fn Adapter(comptime Runtime: type, comptime caps: core.PlatformCapabilities) type {
    return struct {
        const vtab = core.Presentation.VTab{
            .createSurfaceForWindow = &createSurfaceForWindow,
            .destroySurface = &destroySurface,
        };

        fn createSurfaceForWindow(
            ctx: *anyopaque,
            window_handle: core.WindowSystem.WindowHandle,
            surface_handle: core.Graphics.SurfaceHandle,
        ) anyerror!void {
            if (!caps.graphics or !caps.present or !caps.window_system) {
                @compileError("Surface creation requires graphics, present, and window system capabilities.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            switch (runtime.window_system) {
                .glfw => |*glfw_backend| switch (runtime.graphics) {
                    .vulkan => |*vulkan_backend| {
                        const window = try glfw_backend.nativeWindow(window_handle);
                        try vulkan_backend.createSurfaceForGlfwWindow(window, surface_handle);
                    },
                },
            }
        }

        fn destroySurface(ctx: *anyopaque, surface_handle: core.Graphics.SurfaceHandle) void {
            if (!caps.graphics or !caps.present) {
                @compileError("Surface destruction requires graphics and present capabilities.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            switch (runtime.graphics) {
                .vulkan => |*vulkan_backend| vulkan_backend.graphicsContext().destroySurface(surface_handle),
            }
        }
    };
}
