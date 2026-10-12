// The device's global bindless tables, set 0 of every pipeline layout built with
// `PipelineLayout.Desc.global_tables` (see `Gpu.Context.textureIndex`). Every texture and sampler has
// one stable index here for its whole life, the same in every shader:
//
//   texture(sampler2D(u_textures[texture_index], u_samplers[sampler_index]), uv)
//
// Index with `nonuniformEXT(...)` when the index varies within a draw (per quad, per vertex); a push
// constant is uniform and needs no qualifier. Must match `vulkan/Resources/GlobalTables.zig`.
#extension GL_EXT_nonuniform_qualifier : require

layout(set = 0, binding = 0) uniform sampler u_samplers[];
layout(set = 0, binding = 1) uniform texture2D u_textures[];
