//! A glTF model, read and placed in egg-9's space: what every bake from a model starts from — a mesh
//! drawn (`mesh/`) and a collision mesh (`collision_mesh/`).

/// The model through cgltf. See `Gltf.zig`.
pub const Gltf = @import("Gltf.zig");
/// A primitive into egg-9's space. See `convert.zig`.
pub const convert = @import("convert.zig");

test {
    _ = @import("Gltf.zig");
    _ = @import("convert.zig");
    _ = @import("test_model.zig");
}
