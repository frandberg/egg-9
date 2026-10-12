//! The presentation service an app sees (`application.Presentation`): surfaces for its windows, which the
//! runtime owns from creation to destruction — including keeping each one its window's size
//! (`SurfacePairs`, `runtime.zig`).

const core = @import("core");
const application = @import("application");

pub fn create(comptime Runtime: type, comptime config: application.Config, runtime: *Runtime) application.Presentation {
    if (config.gpu == null or !comptime config.gpu.?.enablePresentation() or config.window_system == null) {
        @compileError("Presentation requires gpu, presentation, and window system to be configured.");
    }
    return .{
        .ctx = runtime,
        .vtab = &Adapter(Runtime, config).vtab,
    };
}

fn Adapter(comptime Runtime: type, comptime config: application.Config) type {
    return struct {
        const vtab = application.Presentation.VTab{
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
            // Room for the pair first, so a surface is never created that the runtime could not keep
            // its window's size.
            try runtime.surfaces.pairs.ensureUnusedCapacity(runtime.allocator, 1);
            switch (runtime.window_system) {
                .glfw => |*glfw_backend| switch (runtime.gpu) {
                    .vulkan => |*vulkan_backend| {
                        const window = try glfw_backend.nativeWindow(window_handle);
                        try vulkan_backend.createSurfaceForGlfwWindow(window, surface_handle);
                    },
                },
            }
            runtime.surfaces.add(runtime.allocator, window_handle, surface_handle) catch unreachable;
        }

        fn destroySurface(ctx: *anyopaque, surface_handle: core.Gpu.SurfaceHandle) void {
            if (config.gpu == null or !comptime config.gpu.?.enablePresentation()) {
                @compileError("Surface destruction requires gpu and presentation to be configured.");
            }

            const runtime: *Runtime = @ptrCast(@alignCast(ctx));
            runtime.surfaces.remove(surface_handle);
            switch (runtime.gpu) {
                .vulkan => |*vulkan_backend| vulkan_backend.destroySurface(surface_handle),
            }
        }
    };
}
