//! What a 3D scene's entities hold: the engine's 3D components and nothing else, each the system's that
//! consumes it — the mesh and the light the 3D renderer's, the camera the cameras', the body 3D
//! physics'. `Scene3D` is the scene's store of them.
//!
//! Field order is the order components are written in a file, so it is the file's diff order too.

const asset = @import("asset");
const math = @import("math");
const Tag = @import("../scene/tag.zig").Tag;
const meshes = @import("../renderer3d/mesh/meshes.zig");
const lights = @import("../renderer3d/light/lights.zig");
const cameras = @import("../camera/cameras.zig");
const physics3d = @import("../physics3d/physics3d.zig");
const audio = @import("../audio/audio.zig");

comptime {
    // The build reads a 3D scene file's tags by this key without the engine.
    @import("../scene/tags.zig").checkTagComponent(@This());
}

/// The entity's tag: what code finds it by, as a constant the build generates
/// (`asset_names.courtyard_entities.player`), and what an editor lists it by. Every entity of a scene
/// has one, one entity's within its scene and never empty (`Tag`).
tag: Tag,
/// The entity this one's `transform` is relative to. Without one, its transform is relative to the
/// world. Where it ends up is `Hierarchy`'s to compute; nothing is stored but this uuid.
parent: asset.EntityUuid,
/// Where it is, relative to its parent, or to the world when it has none: left-handed, +y up, +z
/// forward.
transform: math.Transform3D,
/// What it looks like: a mesh asset, placed by the transform.
mesh: meshes.Mesh,
/// A light at its position — a directional one along its +z, or a point light (`Light.kind`).
light: lights.Light,
/// A sound it plays from its position.
source: audio.Source,
/// A view of the scene from where the transform puts it; the scene's settings name the one it starts
/// with (`Settings.camera`).
camera: cameras.SceneCamera,
/// How it moves and collides, placed and turned by the transform.
body: physics3d.BodyDesc,
