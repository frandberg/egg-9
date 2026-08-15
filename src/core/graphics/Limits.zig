shader_data: ShaderData,
buffers: Buffers,
textures: Textures,
max_shader_constants_size: u32,

pub const ShaderData = struct {
    max_bound_sets: u32,

    max_textures_per_stage: u32,
    max_textures_per_pipeline_layout: u32,
    max_textures_per_shader_set: u32,

    max_samplers_per_stage: u32,
    max_samplers_per_pipeline_layout: u32,
    max_samplers_per_shader_set: u32,

    max_texture_samplers_per_stage: u32,
    max_texture_samplers_per_pipeline_layout: u32,
    max_texture_samplers_per_shader_set: u32,

    max_uniform_buffers_per_stage: u32,
    max_uniform_buffers_per_pipeline_layout: u32,
    max_uniform_buffers_per_shader_set: u32,

    max_storage_buffers_per_stage: u32,
    max_storage_buffers_per_pipeline_layout: u32,
    max_storage_buffers_per_shader_set: u32,

    max_resources_per_stage: u32,
};

pub const Buffers = struct {
    max_uniform_buffer_range: u64,
    max_storage_buffer_range: u64,
    min_uniform_buffer_offset_alignment: u64,
    min_storage_buffer_offset_alignment: u64,
};

pub const Textures = struct {
    max_2d_size: u32,
    max_array_layers: u32,
    max_sampler_anisotropy: f32,
};
