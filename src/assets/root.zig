//! The asset vocabulary and file formats.
//!
//! Two layers, split by whether a thing needs an asset's *identity*:
//!
//!   * `format/` is pure `std` and has no named imports, ever. The build graph `@import`s it by
//!     relative path, which is only possible because of that — see `format/format.zig` for the
//!     full reasoning and the grep that checks it.
//!   * everything here — `Uuid`, the kind-typed handles, `Registry`, `Manifest` — needs `utils`
//!     for the uuid generic, so it is a named-import module and the build graph cannot see it. The
//!     build reaches these through the `asset_tool` executable instead
//!     (`src/tools/asset_tool/main.zig`), which is what keeps one definition of every format.
//!
//! Formats only — *producing* artifacts is not here. The build system already has the right
//! primitives for that (`addRunArtifact` for shaders, `addCopyFile` for textures), each cached
//! per-artifact for free; see `build/assets/assets.zig`.

const format = @import("format/format.zig");
const handle = @import("handle.zig");

pub const shader = format.shader;
pub const texture = format.texture;
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
pub const atlas = format.atlas;

pub const Kind = format.Kind;
pub const MetaData = format.MetaData;
pub const AssetSpec = format.AssetSpec;
pub const nameFromSourcePath = format.nameFromSourcePath;

pub const artifactPath = format.artifactPath;
pub const shaderArtifactPath = format.shaderArtifactPath;
pub const textureArtifactPath = format.textureArtifactPath;
pub const atlasArtifactPath = format.atlasArtifactPath;
pub const atlasPagePath = format.atlasPagePath;

pub const Uuid = handle.Uuid;
pub const Handle = handle.Handle;
pub const TextureHandle = handle.TextureHandle;
pub const ShaderHandle = handle.ShaderHandle;
pub const AtlasHandle = handle.AtlasHandle;

/// Hand-authored, committed: the source assets a project has.
pub const Registry = @import("registry.zig");
/// Generated from a `Registry`: which artifact file backs which asset.
pub const Manifest = @import("manifest.zig");

test {
    _ = @import("format/format.zig");
    _ = @import("registry.zig");
    _ = @import("manifest.zig");
}
