const std = @import("std");

const texture = @import("texture.zig");
const shader = @import("shader.zig");
const AtlasLayout = @import("AtlasLayout.zig");
const scene = @import("scene.zig");
const Tilemap = @import("Tilemap.zig");
const prefab = @import("prefab.zig");
const font = @import("font.zig");
const animator = @import("animator.zig");
const mesh = @import("mesh.zig");
const collision_mesh = @import("collision_mesh.zig");
const sound = @import("sound.zig");
const Rig = @import("Rig.zig");
const RigClip = @import("RigClip.zig");

pub const Kind = enum {
    texture,
    shader,
    /// A sprite sheet: one page image plus named regions, in Aseprite/TexturePacker JSON. One asset
    /// rather than a texture plus a layout referencing it — see `AtlasLayout.zig`.
    atlas,
    /// Authored entities, in `engine.scene`'s JSON format. Read by the app as bytes; see `scene.zig`.
    scene,
    /// A grid of atlas sprites, in `Tilemap.zig`'s format. Parsed by the build and the loader alike.
    tilemap,
    /// A tree of entities without a place, in a scene file's shape, which a scene's instances take
    /// theirs from. Read by the app as bytes; see `prefab.zig`.
    prefab,
    /// A TrueType face baked at build time into a distance-field page and its glyphs' metrics, in
    /// `FontLayout.zig`'s format. One asset that owns its page, as an atlas does; see `font.zig`.
    font,
    /// States playing an atlas's frame tags, the parameters an app sets and the transitions between
    /// them, in `engine.animation`'s JSON format: what entities name to animate their sprites. Read by
    /// the app as bytes; see `animator.zig`.
    animator,
    /// A model baked at build time from glTF into a layout, a buffer of vertices and indices, and the
    /// texture pages its materials name, in `MeshLayout.zig`'s format. One asset that owns its buffer
    /// and pages; see `mesh.zig`.
    mesh,
    /// A model baked at build time from glTF into the triangles a static body collides as — welded,
    /// their real edges marked, a tree of boxes over them — in `CollisionMeshLayout.zig`'s format. One
    /// asset that owns its buffer; see `collision_mesh.zig`.
    collision_mesh,
    /// A WAV or an Ogg Vorbis file baked at build time into its frames at 16 bits, at its own rate, in
    /// `SoundClip.zig`'s format: what a voice plays. See `sound.zig`.
    sound,
    /// A 2D skeleton of bones, the slots its parts are drawn in and the parts — atlas sprites — in
    /// `Rig.zig`'s format: what entities name to be drawn as a jointed figure. Its atlases are named
    /// inside the file. Parsed by the build and the loader alike.
    rig,
    /// One animation of a rig — its bones moved over time, its parts swapped, its events — in
    /// `RigClip.zig`'s format. Names its rig inside the file, and the build checks it against that rig.
    /// Parsed by the build and the loader alike.
    rig_clip,

    pub fn toString(self: Kind) []const u8 {
        return switch (self) {
            inline else => |kind| @tagName(kind),
        };
    }
};

/// Serializes as `{"<kind>": {...}}` — `std.json` derives both directions for a tagged union, so
/// the kind is the key rather than a sibling field and can never disagree with its payload.
pub const MetaData = union(Kind) {
    texture: texture.MetaData,
    shader: shader.MetaData,
    atlas: AtlasLayout.MetaData,
    scene: scene.MetaData,
    tilemap: Tilemap.MetaData,
    prefab: prefab.MetaData,
    font: font.MetaData,
    animator: animator.MetaData,
    mesh: mesh.MetaData,
    collision_mesh: collision_mesh.MetaData,
    sound: sound.MetaData,
    rig: Rig.MetaData,
    rig_clip: RigClip.MetaData,
};
