//! The Metal backend in the runtime: started with nothing opened first — the framework is linked — and
//! where it meets the window system, through the `*_integration` module for the pair
//! (`metal_glfw_integration`, `metal_cocoa_integration`).

const std = @import("std");
const core = @import("core");
const config = @import("config");
const metal = @import("metal_api");
const install_options = @import("install_options");
const WindowSystemBackend = @import("../window_system.zig").Backend;

/// Where Metal meets the window system: a layer on a window's view, and where its drawables come from
/// — the layer when asked, or a display link that hands each frame one.
const integration = switch (install_options.window_system) {
    .glfw => @import("metal_glfw_integration"),
    .cocoa => @import("metal_cocoa_integration"),
};
const drawables: metal.DrawableSource = switch (install_options.window_system) {
    .glfw => .acquired,
    .cocoa => .handed,
};

/// Nothing: Metal is a framework the program links, with no library to open before the window system.
pub const Bootstrap = struct {
    pub fn deinit(_: *Bootstrap) void {}
};

/// What `open` fails with: nothing.
pub const OpenError = error{};

pub fn open(_: std.mem.Allocator, _: *std.process.Environ.Map) OpenError!Bootstrap {
    return .{};
}

/// How much the backend logs unless the program's `std_options` says otherwise, as
/// `log_scope_levels` holds it (`main.zig`).
pub const default_log_scope_levels = [_]std.log.ScopeLevel{metal.default_log_scope_level};

pub fn Backend(comptime gpu_config: config.GpuConfig) type {
    return metal.Backend(gpu_config);
}

/// What `start` fails with: the backend's own start.
pub fn StartError(comptime gpu_config: config.GpuConfig) type {
    return Backend(gpu_config).InitError;
}

/// Starts the backend. A window system needs nothing of it before its surfaces are made.
pub fn start(
    comptime gpu_config: config.GpuConfig,
    allocator: std.mem.Allocator,
    _: Bootstrap,
    _: ?*WindowSystemBackend,
    _: *std.process.Environ.Map,
) StartError(gpu_config)!Backend(gpu_config) {
    return Backend(gpu_config).init(allocator);
}

/// Nothing to hand over: the window system finds no library of the backend's.
pub fn connectWindowSystem(_: *const Bootstrap) void {}

/// What `createSurface` fails with: the window's size and native window, its view, and the backend
/// adopting its layer.
pub fn CreateSurfaceError(comptime gpu_config: config.GpuConfig) type {
    return core.WindowSystem.Context.Error || error{WindowNotFound} || integration.Error || Backend(gpu_config).AdoptSurfaceError;
}

/// A surface for `window`, at its framebuffer size, owned by `gpu` as `surface_handle`: a layer on the
/// window's view.
pub fn createSurface(
    comptime gpu_config: config.GpuConfig,
    gpu: *Backend(gpu_config),
    window_system: *WindowSystemBackend,
    window: core.WindowSystem.WindowHandle,
    surface_handle: core.Gpu.Surface.Handle,
) CreateSurfaceError(gpu_config)!void {
    const size = try window_system.windowSystemContext().framebufferSize(window);
    const layer = try integration.attachLayer(try window_system.nativeWindow(window));
    // The backend keeps its own reference; the view keeps the layer for the window's life.
    defer layer.release();
    try gpu.adoptSurface(layer, size, surface_handle, drawables);
}
