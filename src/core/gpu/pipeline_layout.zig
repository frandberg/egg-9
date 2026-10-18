const utils = @import("utils");
const ShaderData = @import("shader_data.zig");
const ShaderConstants = @import("shader_constants.zig");

pub const Handle = utils.DistinctInt(.pipeline_layout, u32);

/// **Set 0 of every pipeline layout is the device's global tables** — every texture and sampler,
/// indexed by `Context.textureIndex`/`samplerIndex` (`src/core/gpu/bindless.glsl`). Binding a
/// pipeline binds them, so no render system names or binds them. `shader_data_layouts` are sets 1 and
/// up, in order, and `CommandBuffer.bindShaderData` takes those set numbers.
pub const Desc = struct {
    shader_data_layouts: []const ShaderData.LayoutHandle = &.{},
    shader_constants: []const ShaderConstants.Range = &.{},
};
