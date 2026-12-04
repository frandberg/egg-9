//! The Vulkan backend in the runtime: its loader opened first, the backend started on it, and where it
//! meets each window system, through the `*_integration` module for the pair (`vulkan_glfw_integration`).

const std = @import("std");
const core = @import("core");
const config = @import("config");
const vulkan = @import("vulkan_api");
const vulkan_glfw = @import("vulkan_glfw_integration");
const install_options = @import("install_options");
const WindowSystemBackend = @import("../window_system_backend.zig").WindowSystemBackend;

/// The Vulkan loader: the library every entry point is resolved from, so it outlives the backend.
pub const Bootstrap = vulkan.Loader;

/// What `open` fails with: the Vulkan library not found or not usable.
pub const OpenError = vulkan.Loader.InitError;

/// Opens the Vulkan library as the install found it: bundled, beside a local SDK, or the system's.
pub fn open(allocator: std.mem.Allocator, environ: *std.process.Environ.Map) OpenError!Bootstrap {
    const installation: vulkan.Loader.InstallationKind = switch (install_options.kind) {
        .default => .default,
        .portable => .portable,
        .dist => .dist,
    };
    return vulkan.Loader.init(installation, allocator, environ.get("VULKAN_SDK"));
}

/// How much the backend logs unless the program's `std_options` says otherwise, as
/// `log_scope_levels` holds it (`main.zig`).
pub const default_log_scope_levels = [_]std.log.ScopeLevel{vulkan.default_log_scope_level};

pub fn Backend(comptime gpu_config: config.GpuConfig) type {
    return vulkan.Backend(gpu_config);
}

/// What `start` fails with: the backend's own start, what the window system says presenting needs,
/// and an `EGG9_TRANSFER_QUEUE` that names no preference.
pub fn StartError(comptime gpu_config: config.GpuConfig) type {
    return Backend(gpu_config).InitError || vulkan_glfw.Error || error{TransferQueuePreferenceInvalid};
}

/// Starts the backend on the opened library, presenting through `window_system` when there is one.
pub fn start(
    comptime gpu_config: config.GpuConfig,
    allocator: std.mem.Allocator,
    bootstrap: Bootstrap,
    /// The window system it will present through, already started; `null` for headless.
    window_system: ?*WindowSystemBackend,
    environ: *std.process.Environ.Map,
) StartError(gpu_config)!Backend(gpu_config) {
    const wsi: ?vulkan.Wsi = if (window_system) |ws| switch (ws.*) {
        .glfw => try vulkan_glfw.wsi(),
    } else null;
    return Backend(gpu_config).init(allocator, bootstrap, wsi, try vulkan.readTransferQueuePreference(environ));
}

/// Hands the window system the library the runtime opened. **Before the window system starts**: GLFW
/// reads the loader as an init hint, and ignores it afterwards.
pub fn connectWindowSystem(bootstrap: *const Bootstrap, window_system_api: config.WindowSystemApi) void {
    switch (window_system_api) {
        .glfw => vulkan_glfw.initLoader(bootstrap.getInstanceProcAddr),
    }
}

/// What `createSurface` fails with: the window's size and native window, the window system making the
/// surface, and the backend adopting it.
pub fn CreateSurfaceError(comptime gpu_config: config.GpuConfig) type {
    return core.WindowSystem.Context.Error || vulkan_glfw.Error || Backend(gpu_config).AdoptSurfaceError;
}

/// A surface for `window`, at its framebuffer size, owned by `gpu` as `surface_handle`.
pub fn createSurface(
    comptime gpu_config: config.GpuConfig,
    gpu: *Backend(gpu_config),
    window_system: *WindowSystemBackend,
    window: core.WindowSystem.WindowHandle,
    surface_handle: core.Gpu.Surface.Handle,
) CreateSurfaceError(gpu_config)!void {
    const size = try window_system.windowSystemContext().framebufferSize(window);
    switch (window_system.*) {
        .glfw => |*glfw_backend| {
            const surface = try vulkan_glfw.createSurface(try glfw_backend.nativeWindow(window), gpu.instance());
            try gpu.adoptSurface(surface, size, surface_handle);
        },
    }
}
