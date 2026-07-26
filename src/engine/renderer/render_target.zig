const Gfx = @import("../graphics/Graphics.zig");
pub const RenderTarget = union(enum) {
    surface: Gfx.SurfaceHandle,
};
