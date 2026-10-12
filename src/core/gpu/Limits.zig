//! What the device can actually do, for the decisions a consumer has to size up front.
//!
//! Trimmed to what is answerable without naming a backend's own accounting. It used to be a
//! field-for-field transcription of `VkPhysicalDeviceLimits` — `max_textures_per_stage` ←
//! `maxPerStageDescriptorSampledImages`, and a `_per_stage`/`_per_pipeline_layout`/`_per_shader_set`
//! triple for each descriptor type, which is Vulkan's split and translates to nothing on a Metal
//! argument buffer or a D3D12 descriptor heap. Nothing read any of it, so there was no reader to
//! break by cutting it back.

/// Largest square texture the device will create. An asset loader's bound.
max_texture_2d_size: u32,
/// Layers in an array texture.
max_texture_array_layers: u32,
/// Ceiling on `Sampler.Desc`'s anisotropy, when that exists.
max_sampler_anisotropy: f32,
/// Bytes of shader constants one pipeline layout may declare across all stages.
max_shader_constants_size: u32,
/// Elements a `bindless` texture binding may hold.
///
/// This is the one that matters and the one that is easy to get wrong. A bindless binding is bounded
/// by the device's *update-after-bind* limit, not by the ordinary sampled-image limit — on an M4 Pro
/// those are 1,000,000 and 256 respectively, so sizing a table against the wrong one is the
/// difference between a 4096-entry array working and failing to allocate.
max_bindless_textures: u32,
/// Elements a `bindless` sampler binding may hold — the update-after-bind sampler limit, by the same
/// reasoning. Bounds the global sampler table.
max_bindless_samplers: u32,
/// Alignment a uniform buffer binding's offset must satisfy.
min_uniform_buffer_offset_alignment: u64,
/// Alignment a storage buffer binding's offset must satisfy.
min_storage_buffer_offset_alignment: u64,
/// Largest range one uniform buffer binding may cover.
max_uniform_buffer_range: u64,
/// Largest range one storage buffer binding may cover.
max_storage_buffer_range: u64,
