//! The surfaces the runtime makes for the windows of an app's canvases, from creation to destruction —
//! including keeping each one its window's size (`SurfacePairs`, `runtime.zig`). No app creates or
//! destroys a surface: it declares canvases, and is handed each as a `core.WindowSystem.Canvas`
//! (`canvases.zig`).

const core = @import("core");
const integration = @import("../Platform/integration.zig");

/// A surface for `window`, recorded as showing it so a resize reaches it.
pub fn createSurface(comptime Runtime: type, runtime: *Runtime, window: core.WindowSystem.WindowHandle) !core.Gpu.SurfaceHandle {
    const surface = core.Gpu.SurfaceHandle.next();
    // Room for the pair first, so a surface is never created that the runtime could not keep its
    // window's size.
    try runtime.surfaces.pairs.ensureUnusedCapacity(runtime.allocator, 1);
    try integration.createSurface(&runtime.gpu, &runtime.window_system, window, surface);
    runtime.surfaces.add(runtime.allocator, window, surface) catch unreachable;
    return surface;
}

/// Waits for the device: an in-flight frame may still be presenting to it.
pub fn destroySurface(comptime Runtime: type, runtime: *Runtime, surface: core.Gpu.SurfaceHandle) void {
    runtime.surfaces.remove(surface);
    runtime.gpu.destroySurface(surface);
}
