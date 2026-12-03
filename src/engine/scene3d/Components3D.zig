//! What a 3D scene's entities hold: the engine's 3D components and nothing else, each the system's that
//! consumes it — the mesh and the light the 3D renderer's, the camera the cameras', the body 3D
//! physics'. `Scene3D` is the scene's store of them.

const asset = @import("asset");
const math = @import("math");
const Tag = @import("../scene/tag.zig").Tag;
const meshes = @import("../renderer3d/mesh/meshes.zig");
const lights = @import("../renderer3d/light/lights.zig");
const cameras = @import("../camera/cameras.zig");
const physics3d = @import("../physics3d/physics3d.zig");

comptime {
    // The build reads a 3D scene file's tags by this key without the engine.
    @import("../scene/tags.zig").checkTagComponent(@This());
}

tag: Tag,
parent: asset.EntityUuid,
/// Relative to its parent, or to the world when it has none: left-handed, +y up, +z forward.
transform: math.Transform3D,
mesh: meshes.Mesh,
light: lights.Light,
camera: cameras.SceneCamera,
body: physics3d.BodyDesc,
