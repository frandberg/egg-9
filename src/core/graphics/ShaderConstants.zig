const ShaderData = @import("ShaderData.zig");

pub const Range = struct {
    offset: u32 = 0,
    size: u32,
    visibility: ShaderData.Visibility,
};
