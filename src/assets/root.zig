//! The asset vocabulary and file formats.
//!
//! Two layers, split by whether a thing needs an asset's *identity*:
//!
//!   * `format/` is pure `std` and has no named imports, ever. The build graph `@import`s it by
//!     relative path, which is only possible because of that — see `format/format.zig` for the
//!     full reasoning and the grep that checks it.
//!   * `handle.zig`, `Registry.zig` and `Manifest.zig` need `utils` for the uuid generic, so this
//!     is a named-import module and the build graph cannot see it. The
//!     build reaches these through the `asset_registry` executable instead
//!     (`src/tools/asset_registry/main.zig`), which is what keeps one definition of every format.
//!
//! Producing artifacts is not here — see `format/format.zig`, which states why once.

const format = @import("format/format.zig");
const handle = @import("handle.zig");

pub const shader = format.shader;
pub const texture = format.texture;
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
pub const AtlasLayout = format.AtlasLayout;
/// Authored entities: the empty metadata, the envelope and the entities' tags. Their components are
/// `engine.scene`'s.
pub const scene = format.scene;
/// A grid of atlas sprites — format, parser and writer.
pub const Tilemap = format.Tilemap;
/// One entity's components without a place. Only the empty metadata; a prefab is a scene file of one
/// entity, read by `engine.scene`.
pub const prefab = format.prefab;
/// How a font is baked: its registry metadata.
pub const font = format.font;
/// A baked font: glyphs in a distance-field page, with their metrics — format, parser and writer.
pub const FontLayout = format.FontLayout;
/// What every packed page shares — an atlas's and a font's.
pub const pages = format.pages;

pub const manifest_file_name = format.manifest_file_name;
pub const max_source_bytes = format.max_source_bytes;

pub const Kind = format.Kind;
pub const MetaData = format.MetaData;
pub const nameFromSourcePath = format.nameFromSourcePath;

// `artifactPath` and its per-kind variants are deliberately *not* re-exported: nothing reaches
// them through `asset`, and the build gets them from `format/` directly. `pagePath` is, because the
// runtime loader needs it to derive an atlas's or a font's page from its layout's artifact path.
pub const pagePath = format.pagePath;

pub const Handle = handle.Handle;
pub const TextureHandle = handle.TextureHandle;
pub const ShaderHandle = handle.ShaderHandle;
pub const AtlasHandle = handle.AtlasHandle;
pub const SceneHandle = handle.SceneHandle;
pub const TilemapHandle = handle.TilemapHandle;
pub const PrefabHandle = handle.PrefabHandle;
pub const FontHandle = handle.FontHandle;
/// An authored entity's identity in a scene file. See `handle.zig`.
pub const EntityUuid = handle.EntityUuid;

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
