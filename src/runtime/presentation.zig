const core = @import("core");

pub fn create(comptime Runtime: type, comptime config: core.Config, runtime: *Runtime) core.Presentation {
    if (config.graphics == null or !comptime config.graphics.?.enablePresentation() or config.window_system == null) {
        @compileError("Presentation requires graphics, presentation, and window system to be configured.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime, config).vtab,
    };
}

pub fn windowSystemApi(comptime config: core.Config) ?core.WindowSystemApi {
    if (config.graphics == null or !comptime config.graphics.?.enablePresentation()) return null;

    if (config.window_system == null) {
        @compileError("Presentation requires a window system to provide graphics presentation support.");
    }
    return .glfw;
}

fn Adapter(comptime Runtime: type, comptime config: core.Config) type {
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
            if (config.graphics == null or !comptime config.graphics.?.enablePresentation() or config.window_system == null) {
                @compileError("Surface creation requires graphics, presentation, and window system to be configured.");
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
            if (config.graphics == null or !comptime config.graphics.?.enablePresentation()) {
                @compileError("Surface destruction requires graphics and presentation to be configured.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            switch (runtime.graphics) {
                .vulkan => |*vulkan_backend| vulkan_backend.graphicsContext().destroySurface(surface_handle),
            }
        }
    };
}
