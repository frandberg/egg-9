const utils = @import("utils");
const ShaderData = @import("ShaderData.zig");
const ShaderConstants = @import("ShaderConstants.zig");

pub const Handle = utils.DistinctInt(.pipeline_layout, u32);

pub const Desc = struct {
    shader_data_layouts: []const ShaderData.LayoutHandle = &.{},
    shader_constants: []const ShaderConstants.Range = &.{},
};
