//! The asset *formats* — everything about an asset that does not involve its identity.
//!
//! **Pure `std`: no file in this directory may have a named import, ever.** That constraint is
//! load-bearing, not stylistic. `build/assets/assets.zig` and `build/internal/shaders.zig`
//! `@import` these files by relative path, and build.zig's own compilation can resolve nothing but
//! `std` — a named module cannot be injected into it, because modules only exist once `build()`
//! runs. Keeping this directory import-free is what lets the build graph share `Kind`, `MetaData`,
//! `AssetSpec` and the artifact-path scheme instead of re-implementing them.
//!
//! Check it with:
//!   grep -rn '@import("' src/assets/format/ | grep -v '\.zig")'
//! which must report nothing but `std`.
//!
//! Identity lives one level up, in `src/assets/handle.zig`, because `Uuid` comes from the `utils`
//! module — a named import, and therefore not reachable from here. `Registry` and `Manifest` sit up
//! there with it; the build reaches those through `asset_tool` rather than by importing them.
//!
//! Formats only — *producing* artifacts is not here. The build system already has the right
//! primitives for that (`addRunArtifact` for shaders, `addCopyFile` for textures), each cached
//! per-artifact for free; see `build/assets/assets.zig`.

const kind = @import("kind.zig");
const spec = @import("spec.zig");
const artifact_path = @import("artifact_path.zig");

pub const shader = @import("shader.zig");
pub const texture = @import("texture.zig");
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
pub const atlas = @import("atlas.zig");

pub const Kind = kind.Kind;
pub const MetaData = kind.MetaData;

pub const AssetSpec = spec.AssetSpec;
pub const nameFromSourcePath = spec.nameFromSourcePath;

pub const artifactPath = artifact_path.artifactPath;
pub const shaderArtifactPath = artifact_path.shaderArtifactPath;
pub const textureArtifactPath = artifact_path.textureArtifactPath;
pub const atlasArtifactPath = artifact_path.atlasArtifactPath;
pub const atlasPagePath = artifact_path.atlasPagePath;

test {
    _ = @import("artifact_path.zig");
    _ = @import("spec.zig");
    _ = @import("atlas.zig");
}
