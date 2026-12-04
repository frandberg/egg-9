// The device's global bindless tables, sets 0 and 1 of every pipeline layout (see
// `Gpu.Context.textureIndex` and `PipelineLayout.Desc`). Every texture and sampler has one stable index here for its whole life,
// the same in every shader:
//
//   texture(sampler2D(u_textures[texture_index], u_samplers[sampler_index]), uv)
//
// Index with `nonuniformEXT(...)` when the index varies within a draw (per quad, per vertex); a push
// constant is uniform and needs no qualifier. Must match `src/vulkan/resources/GlobalTables.zig`.
//
// A set of its own each: an array of unknown length is alone in its set, which is what lets a backend
// without descriptor sets hold each table as one buffer of its own (Metal's argument buffers).
#extension GL_EXT_nonuniform_qualifier : require

layout(set = 0, binding = 0) uniform texture2D u_textures[];
layout(set = 1, binding = 0) uniform sampler u_samplers[];
