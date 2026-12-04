const utils = @import("utils");
const ShaderConstants = @import("shader_constants.zig");

pub const Handle = utils.DistinctInt(.pipeline_layout, u32);

/// What a pipeline's shaders are handed besides the device's global tables: the ranges of constants
/// `CommandBuffer.setShaderConstants` sets. Every texture and sampler is reached through the global
/// tables, indexed by `Context.textureIndex`/`samplerIndex` (`src/core/gpu/bindless.glsl`), and every
/// buffer by its address (`Context.gpuAddress`): binding a pipeline brings the tables with it, so no
/// render system names or binds them.
pub const Desc = struct {
    shader_constants: []const ShaderConstants.Range = &.{},
};
