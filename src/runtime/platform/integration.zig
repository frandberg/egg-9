//! Where the runtime's window-system backend and GPU backend meet: the GPU library handed to the
//! window system, what the GPU needs from it to present, and surfaces from its windows.
//!
//! Each pairing is an `*_integration` module (`vulkan_glfw_integration`); this file picks the one for
//! the pair an app is configured with, so neither backend wrapper names the other's backend.

const core = @import("core");
const config = @import("config");
const vulkan = @import("vulkan_api");
const vulkan_glfw = @import("vulkan_glfw_integration");
const gpu_backend = @import("gpu_backend.zig");
const Bootstrap = gpu_backend.Bootstrap;
const GpuBackend = gpu_backend.GpuBackend;
const WindowSystemBackend = @import("window_system_backend.zig").WindowSystemBackend;

/// Hand the window system the GPU library the runtime opened. **Before the window system starts**:
/// GLFW reads the loader as an init hint, and ignores it afterwards.
pub fn connectLoader(bootstrap: *const Bootstrap, window_system_api: config.WindowSystemApi) void {
    switch (bootstrap.*) {
        .vulkan => |loader| switch (window_system_api) {
            .glfw => vulkan_glfw.initLoader(loader.getInstanceProcAddr),
        },
    }
}

/// What `vulkanWsi` fails with: the window system's own errors, asked what it needs.
pub const VulkanWsiError = vulkan_glfw.Error;

/// What the Vulkan backend needs from `window_system` to present through it.
pub fn vulkanWsi(window_system: *WindowSystemBackend) VulkanWsiError!vulkan.Wsi {
    return switch (window_system.*) {
        .glfw => try vulkan_glfw.wsi(),
    };
}

/// What `createSurface` fails with: the window's size and native window, the window system making the
/// surface, and the GPU backend adopting it.
pub fn CreateSurfaceError(comptime gpu_config: config.GpuConfig) type {
    return core.WindowSystem.Context.Error || vulkan_glfw.Error || vulkan.Backend(gpu_config).AdoptSurfaceError;
}

/// A surface for `window`, at its framebuffer size, owned by `gpu` as `surface_handle`.
pub fn createSurface(
    comptime gpu_config: config.GpuConfig,
    gpu: *GpuBackend(gpu_config),
    window_system: *WindowSystemBackend,
    window: core.WindowSystem.WindowHandle,
    surface_handle: core.Gpu.Surface.Handle,
) CreateSurfaceError(gpu_config)!void {
    const size = try window_system.windowSystemContext().framebufferSize(window);
    switch (window_system.*) {
        .glfw => |*glfw_backend| switch (gpu.*) {
            .vulkan => |*vulkan_backend| {
                const surface = try vulkan_glfw.createSurface(try glfw_backend.nativeWindow(window), vulkan_backend.instance());
                try vulkan_backend.adoptSurface(surface, size, surface_handle);
            },
        },
    }
}
