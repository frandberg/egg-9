const utils = @import("utils");

pub const Handle = utils.DistinctInt(.render_target, u32);
const wsi = @import("window_system_integration.zig");

pub const RenderTarget = union(enum) {
    surface: wsi.SurfaceHandle,
};
