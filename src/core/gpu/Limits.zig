//! What the device can do, for the decisions a consumer sizes up front (`Context.limits`). Each field
//! is answerable on any backend; none is one backend's own accounting.

/// Largest square texture the device will create. An asset loader's bound.
max_texture_2d_size: u32,
/// Layers in an array texture.
max_texture_array_layers: u32,
/// The most anisotropy a sampler may ask for (`Sampler.Desc.max_anisotropy`): 1 on a device without
/// anisotropic filtering.
max_sampler_anisotropy: f32,
/// Bytes of shader constants one pipeline layout may declare across all stages.
max_shader_constants_size: u32,
/// Elements a `bindless` texture binding may hold, and so the bound on the global texture table.
///
/// The device's *update-after-bind* limit, not its ordinary sampled-image limit, which can be far
/// smaller — 1,000,000 against 256 on an M4 Pro. The backend checks its configured table size
/// against this when it starts.
max_bindless_textures: u32,
/// Elements a `bindless` sampler binding may hold: the update-after-bind sampler limit, and so the
/// bound on the global sampler table.
max_bindless_samplers: u32,
/// Alignment a uniform buffer binding's offset must satisfy.
min_uniform_buffer_offset_alignment: u64,
/// Alignment a storage buffer binding's offset must satisfy.
min_storage_buffer_offset_alignment: u64,
/// Largest range one uniform buffer binding may cover.
max_uniform_buffer_range: u64,
/// Largest range one storage buffer binding may cover.
max_storage_buffer_range: u64,
/// Whether the device runs compute pipelines (`Context.createComputePipeline`,
/// `CommandBuffer.beginComputePass`): `false` refuses them with `error.ComputeUnsupported`.
compute: bool,
/// Whether the device runs mesh shaders (`Pipeline.Primitives.mesh`, `CommandBuffer.drawMeshIndirect`):
/// `false` refuses them with `error.MeshShadersUnsupported`.
mesh_shaders: bool,
/// Whether a render pass can be timed (`Context.createPassTimes`): `false` refuses a set with
/// `error.PassTimesUnsupported`.
pass_times: bool,
/// Whether shaders can count into counters read back a frame late (`Context.createCounters`): `false`
/// refuses a set with `error.CountersUnsupported`.
counters: bool,
