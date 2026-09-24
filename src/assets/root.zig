//! Asset vocabulary and file formats. **Pure `std` — this module has no named imports and must
//! never gain one.**
//!
//! That constraint is load-bearing, not stylistic: `build/assets.zig` `@import`s these files by
//! relative path, and build.zig's own compilation can only resolve `std`. Keeping this module
//! import-free is what lets the build graph share `Registry`/`Manifest` instead of re-implementing
//! them.
//!
//! Formats only — *producing* artifacts is not here. The build system already has the right
//! primitives for that (`addRunArtifact` for shaders, `addCopyFile` for textures), each cached
//! per-artifact for free; see `build/assets.zig`.
//!
//! Check it with:
//!   grep -rn '@import("' src/assets/ | grep -v '\.zig")'
//! which must report nothing but `std`.

const types = @import("types.zig");

pub const shader = @import("shader.zig");
pub const texture = @import("texture.zig");
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
pub const atlas = @import("atlas.zig");

pub const Kind = types.Kind;
pub const MetaData = types.MetaData;
pub const Uuid = types.Uuid;
pub const Handle = types.Handle;
pub const TextureHandle = types.TextureHandle;
pub const ShaderHandle = types.ShaderHandle;
pub const AtlasHandle = types.AtlasHandle;

/// Hand-authored, committed: the source assets a project has.
pub const Registry = @import("registry.zig");
/// Generated from a `Registry`: which artifact file backs which asset.
pub const Manifest = @import("manifest.zig");

test {
    _ = @import("uuid.zig");
    _ = @import("registry.zig");
    _ = @import("manifest.zig");
    _ = @import("atlas.zig");
}
