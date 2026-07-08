const wsi = @import("window_system_integration.zig");

pub const RenderTarget = union(enum) {
    surface: wsi.SurfaceHandle,
};
