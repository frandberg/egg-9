const utils = @import("utils");
const ShaderData = @import("ShaderData.zig");
const ShaderConstants = @import("ShaderConstants.zig");

pub const Handle = utils.DistinctInt(.pipeline_layout, u32);

pub const Desc = struct {
    shader_data_layouts: []const ShaderData.LayoutHandle = &.{},
    shader_constants: []const ShaderConstants.Range = &.{},
    /// Make the device's global tables set 0, the sets above following them. Binding a pipeline
    /// built on this layout binds the tables too. See `Context.textureIndex`.
    global_tables: bool = false,
};
