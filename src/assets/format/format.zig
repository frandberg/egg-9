//! The asset *formats* — everything about an asset that does not involve its identity.
//!
//! **Pure `std`: no file in this directory may have a named import.** The build scripts import these
//! files by relative path, and a build script can resolve nothing but `std` (`src/assets/CLAUDE.md`).
//! Identity, `Registry` and `Manifest` are one level up.

const kind = @import("kind.zig");
const spec = @import("spec.zig");
const artifact_path = @import("artifact_path.zig");

pub const shader = @import("shader.zig");
pub const texture = @import("texture.zig");
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON.
pub const AtlasLayout = @import("AtlasLayout.zig");
/// Authored entities: the (empty) metadata, the envelope and the entities' tags. Their components
/// are the engine's (`engine.scene2d`, `engine.scene3d`).
pub const scene = @import("scene.zig");
/// A scene's collections: named, ordered lists of its entities, in a file of their own beside it —
/// authoring data, never loaded at run time.
pub const Collections = @import("Collections.zig");
/// An animator's file: the (empty) metadata, the envelope and the parameters' names and kinds. The
/// rest is `engine.animation`'s.
pub const animator = @import("animator.zig");
/// A tree of entities without a place: a scene file of them. Only the (empty) metadata.
pub const prefab = @import("prefab.zig");
/// A grid of atlas sprites, with a palette and per-tile collision.
pub const Tilemap = @import("Tilemap.zig");
/// A 2D skeleton of bones, the slots its parts are drawn in and the parts, in `Rig.zig`'s format.
pub const Rig = @import("Rig.zig");
/// One animation of a rig, in `RigClip.zig`'s format.
pub const RigClip = @import("RigClip.zig");
/// How a font is baked: its registry metadata.
pub const font = @import("font.zig");
/// A baked font: its glyphs in a distance-field page, their advances and kerning, its vertical metrics.
pub const FontLayout = @import("FontLayout.zig");
/// What the registry stores for a mesh. See `mesh.zig`.
pub const mesh = @import("mesh.zig");
/// A mesh baked from a model: its buffer, submeshes, materials and pages. See `MeshLayout.zig`.
pub const MeshLayout = @import("MeshLayout.zig");
/// What the registry stores for a collision mesh. See `collision_mesh.zig`.
pub const collision_mesh = @import("collision_mesh.zig");
/// A collision mesh baked from a model: the triangles a static body collides as, which edges are real
/// and a tree of boxes over them. See `CollisionMeshLayout.zig`.
pub const CollisionMeshLayout = @import("CollisionMeshLayout.zig");
/// What the registry stores for a sound. See `sound.zig`.
pub const sound = @import("sound.zig");
/// The files a glTF model reaches beside it. See `gltf.zig`.
pub const gltf = @import("gltf.zig");
/// A texture baked for the GPU — every image the runtime loads: its texels and mip levels, ready to
/// upload. See `TextureImage.zig`.
pub const TextureImage = @import("TextureImage.zig");
/// A sound baked for the mixer — what the baker makes of a WAV or an Ogg Vorbis file: its frames of
/// 16-bit samples at its own rate. See `SoundClip.zig`.
pub const SoundClip = @import("SoundClip.zig");
/// What every page shares — an atlas's, a font's and a mesh's.
pub const pages = @import("pages.zig");
/// The `"format"`/`"version"` envelope every JSON format of ours opens with, checked once for all.
pub const envelope = @import("envelope.zig");
/// Plain data copied, compared and written on one line: what the formats share.
pub const plain_data = @import("plain_data.zig");
/// A game's own components described for a tool built without the game. See `game_components.zig`.
pub const game_components = @import("game_components.zig");
/// A project's description, its `project.zon`, and where its build installs its game.
pub const Project = @import("Project.zig");

/// The generated manifest's filename, beside the artifacts it names. See `artifact_path.zig`.
pub const manifest_file_name = artifact_path.manifest_file_name;
/// A sanity bound on reading one of the pipeline's JSON files. See `spec.zig`.
pub const max_source_bytes = spec.max_source_bytes;

pub const Kind = kind.Kind;
pub const MetaData = kind.MetaData;

pub const AssetSpec = spec.AssetSpec;
pub const makeDefaultName = spec.makeDefaultName;

/// Where a source asset's artifact lives, relative to the artifact root. See `artifact_path.zig`.
pub const makeArtifactPath = artifact_path.makeArtifactPath;
pub const isSameArtifact = artifact_path.isSameArtifact;
pub const makePagePath = artifact_path.makePagePath;
pub const makeAtlasPagePath = artifact_path.makeAtlasPagePath;
pub const makeShaderMslPath = artifact_path.makeShaderMslPath;
pub const makeFontPageName = artifact_path.makeFontPageName;
pub const meshName = artifact_path.meshName;

// Every file, named: a `pub const` re-export does not make a file's tests collected (root `CLAUDE.md`).
test {
    _ = @import("artifact_path.zig");
    _ = @import("spec.zig");
    _ = @import("AtlasLayout.zig");
    _ = @import("Tilemap.zig");
    _ = @import("scene.zig");
    _ = @import("kind.zig");
    _ = @import("prefab.zig");
    _ = @import("shader.zig");
    _ = @import("texture.zig");
    _ = @import("font.zig");
    _ = @import("FontLayout.zig");
    _ = @import("mesh.zig");
    _ = @import("MeshLayout.zig");
    _ = @import("CollisionMeshLayout.zig");
    _ = @import("collision_mesh.zig");
    _ = @import("sound.zig");
    _ = @import("gltf.zig");
    _ = @import("pages.zig");
    _ = @import("TextureImage.zig");
    _ = @import("SoundClip.zig");
    _ = @import("Project.zig");
    _ = @import("envelope.zig");
    _ = @import("plain_data.zig");
    _ = @import("Collections.zig");
    _ = @import("animator.zig");
    _ = @import("Rig.zig");
    _ = @import("RigClip.zig");
    _ = @import("uuid_text.zig");
    _ = @import("game_components.zig");
}
