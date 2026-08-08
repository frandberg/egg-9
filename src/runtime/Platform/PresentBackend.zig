const engine = @import("engine");

const window_system_backend = @import("window_system_backend.zig");
const WindowSystemBackend = window_system_backend.WindowSystemBackend;

const graphics_backend = @import("graphics_backend.zig");
const GraphicsBackend = graphics_backend.GraphicsBackend;
const Graphics = engine.Graphics;
const SurfaceHandle = Graphics.SurfaceHandle;
pub fn createSurfaceForWindow(
    comptime gfx_config: Graphics.Config,
    ws_backend: *WindowSystemBackend,
    gfx_backend: *GraphicsBackend(gfx_config),
    window_handle: engine.WindowSystem.WindowHandle,
    surface_handle: Graphics.SurfaceHandle,
) !void {
    switch (ws_backend.*) {
        .glfw => |*glfw_backend| switch (gfx_backend.*) {
            .vulkan => |*vulkan_backend| {
                const surface_provider = try glfw_backend.vulkanSurfaceProvider(window_handle);
                try vulkan_backend.createSurface(surface_provider, surface_handle);
            },
        },
    }
}
pub fn destroySurface(comptime gfx_config: Graphics.Config, gfx_backend: *GraphicsBackend(gfx_config), surface_handle: SurfaceHandle) void {
    switch (gfx_backend.*) {
        .vulkan => |*vulkan_backend| {
            vulkan_backend.graphicsContext().destroySurface(surface_handle);
        },
    }
}
