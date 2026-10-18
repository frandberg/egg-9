const ShaderData = @import("shader_data.zig");

pub const Range = struct {
    offset: u32 = 0,
    size: u32,
    visibility: ShaderData.Visibility,
};
