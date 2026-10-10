const core = @import("core");

pub fn create(comptime Runtime: type, comptime config: core.Config, runtime: *Runtime) core.Presentation {
    if (config.gpu == null or !comptime config.gpu.?.enablePresentation() or config.window_system == null) {
        @compileError("Presentation requires gpu, presentation, and window system to be configured.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime, config).vtab,
    };
}

pub fn windowSystemApi(comptime config: core.Config) ?core.WindowSystemApi {
    if (config.gpu == null or !comptime config.gpu.?.enablePresentation()) return null;

    if (config.window_system == null) {
        @compileError("Presentation requires a window system to provide gpu presentation support.");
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
            surface_handle: core.Gpu.SurfaceHandle,
        ) anyerror!void {
            if (config.gpu == null or !comptime config.gpu.?.enablePresentation() or config.window_system == null) {
                @compileError("Surface creation requires gpu, presentation, and window system to be configured.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            switch (runtime.window_system) {
                .glfw => |*glfw_backend| switch (runtime.gpu) {
                    .vulkan => |*vulkan_backend| {
                        const window = try glfw_backend.nativeWindow(window_handle);
                        try vulkan_backend.createSurfaceForGlfwWindow(window, surface_handle);
                    },
                },
            }
        }

        fn destroySurface(ctx: *anyopaque, surface_handle: core.Gpu.SurfaceHandle) void {
            if (config.gpu == null or !comptime config.gpu.?.enablePresentation()) {
                @compileError("Surface destruction requires gpu and presentation to be configured.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            switch (runtime.gpu) {
                .vulkan => |*vulkan_backend| vulkan_backend.gpuContext().destroySurface(surface_handle),
            }
        }
    };
}
