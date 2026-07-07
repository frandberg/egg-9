const math = @import("math");
const Gfx = @import("../graphics/Graphics.zig");
const wsi = @import("../graphics/window_system_integration.zig");

const Format = Gfx.Format;

handle: Handle,
format: Format,
size: math.Size2Du,

pub const Handle = union(enum) {
    surface: wsi.SurfaceHandle,
};
