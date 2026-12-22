//! The asset vocabulary and file formats: the kinds of asset and their registry metadata, the
//! registry of source assets and the manifest of built artifacts, the kind-typed handles a game
//! loads assets by, and the formats of atlases, tilemaps, rigs and their clips, scenes, fonts, meshes,
//! collision meshes and sounds.
//!
//! Two layers, split by whether a thing needs an asset's *identity*: `format/` is pure `std`, so the
//! build graph can import it too; the handles, `Registry` and `Manifest` need `utils` for the uuid
//! (`src/assets/CLAUDE.md`).

const format = @import("format/format.zig");
const handle = @import("handle.zig");

pub const shader = format.shader;
pub const texture = format.texture;
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON.
pub const AtlasLayout = format.AtlasLayout;
/// Authored entities: the empty metadata, the envelope and the entities' tags. Their components are
/// `engine.scene`'s.
pub const scene = format.scene;
/// A scene's collections file: named, ordered lists of its entities. See `format/Collections.zig`.
pub const Collections = format.Collections;
/// A grid of atlas sprites — format, parser and writer.
pub const Tilemap = format.Tilemap;
/// A 2D skeleton: its bones, slots and parts (`format/Rig.zig`).
pub const Rig = format.Rig;
/// One animation of a rig (`format/RigClip.zig`).
pub const RigClip = format.RigClip;
/// A tree of entities without a place. Only the empty metadata; a prefab is a scene file of its
/// entities, read by `engine.scene2d`.
pub const prefab = format.prefab;
/// An animator's file: the empty metadata, the envelope and its parameters' names and kinds. The rest
/// is `engine.animation`'s.
pub const animator = format.animator;
/// How a font is baked: its registry metadata.
pub const font = format.font;
/// A baked font: glyphs in a distance-field page, with their metrics — format, parser and writer.
pub const FontLayout = format.FontLayout;
/// What the registry stores for a mesh.
pub const mesh = format.mesh;
/// A baked mesh: its buffer of vertices and indices, its submeshes, materials and pages.
pub const MeshLayout = format.MeshLayout;
/// What the registry stores for a collision mesh.
pub const collision_mesh = format.collision_mesh;
/// A baked collision mesh: its triangles, their real edges and a tree of boxes over them.
pub const CollisionMeshLayout = format.CollisionMeshLayout;
/// What the registry stores for a sound.
pub const sound = format.sound;
/// The files a glTF model reaches beside it, and how one is named.
pub const gltf = format.gltf;
/// What every page shares — an atlas's, a font's and a mesh's.
pub const pages = format.pages;
/// A texture baked for the GPU: its texels and mip levels, ready to upload.
pub const TextureImage = format.TextureImage;
/// A sound baked for the mixer: its frames of 16-bit samples at its own rate.
pub const SoundClip = format.SoundClip;
/// The `"format"`/`"version"` envelope every JSON format of ours opens with — this module's, and an
/// app's own files — checked by one function.
pub const envelope = format.envelope;
/// Plain data — a format's structs — copied whole, compared by content and written as one line of
/// JSON its defaults left out (`format/plain_data.zig`).
pub const plain_data = format.plain_data;
/// A game's own components described — names, fields, kinds and defaults — as its library exports
/// them for an editor built without the game.
pub const game_components = format.game_components;
/// A project's description, its `project.zon`, read by the build and by the editor.
pub const Project = format.Project;

pub const manifest_file_name = format.manifest_file_name;
pub const max_source_bytes = format.max_source_bytes;

pub const Kind = format.Kind;
pub const MetaData = format.MetaData;
pub const makeDefaultName = format.makeDefaultName;

/// Where an atlas's or a font's page sits, given its layout's artifact path. (`makeArtifactPath` is not
/// exported here: `Manifest` and the build call it from `format/` directly.)
pub const makePagePath = format.makePagePath;
/// Where an atlas's page and normal map are baked, given its layout's artifact path and the image named.
pub const makeAtlasPagePath = format.makeAtlasPagePath;

/// Where a shader's MSL sits, given its SPIR-V artifact's path.
pub const makeShaderMslPath = format.makeShaderMslPath;

pub const Handle = handle.Handle;
pub const TextureHandle = handle.TextureHandle;
pub const ShaderHandle = handle.ShaderHandle;
pub const AtlasHandle = handle.AtlasHandle;
pub const SceneHandle = handle.SceneHandle;
pub const TilemapHandle = handle.TilemapHandle;
pub const PrefabHandle = handle.PrefabHandle;
pub const FontHandle = handle.FontHandle;
pub const AnimatorHandle = handle.AnimatorHandle;
pub const MeshHandle = handle.MeshHandle;
pub const CollisionMeshHandle = handle.CollisionMeshHandle;
pub const SoundHandle = handle.SoundHandle;
pub const RigHandle = handle.RigHandle;
pub const RigClipHandle = handle.RigClipHandle;
/// An authored entity's identity in a scene file. See `handle.zig`.
pub const EntityUuid = handle.EntityUuid;
/// An entity of a prefab, apart from a scene's: its uuid in the prefab file, and with its prefab. See
/// `handle.zig`.
pub const PrefabEntityUuid = handle.PrefabEntityUuid;
pub const PrefabEntity = handle.PrefabEntity;
/// An animator's parameters, typed by kind: what the generated `<animator>_parameters` names.
pub const BoolParameter = handle.BoolParameter;
pub const FloatParameter = handle.FloatParameter;
pub const Trigger = handle.Trigger;
/// A rig's bones, slots, attachments, constraints and masks and a rig clip's events, by index: what the
/// generated `<rig>_bones`, `<rig>_slots`, `<rig>_attachments`, `<rig>_constraints`, `<rig>_masks` and
/// `<clip>_events` name.
pub const RigBone = handle.RigBone;
pub const RigSlot = handle.RigSlot;
pub const RigAttachment = handle.RigAttachment;
pub const RigConstraint = handle.RigConstraint;
pub const RigMask = handle.RigMask;
pub const RigEvent = handle.RigEvent;

/// Hand-authored, committed: the source assets a project has.
pub const Registry = @import("Registry.zig");
/// Generated from a `Registry`: which artifact file backs which asset.
pub const Manifest = @import("Manifest.zig");

test {
    _ = @import("format/format.zig");
    _ = @import("Registry.zig");
    _ = @import("Manifest.zig");
    _ = @import("handle.zig");
}
