const RenderTarget = @import("RenderTarget.zig");

target: RenderTarget,
usage: Usage,

pub const Usage = enum {
    color,
    depth,
    stencil,
    depth_stencil,
};
