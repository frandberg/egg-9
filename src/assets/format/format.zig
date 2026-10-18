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
//!   grep -rn 'const .* = @import' src/assets/format/ | grep -v '"std"'
//! which must report only sibling `.zig` paths. (Matching on the declaration rather than on
//! `@import("` is deliberate: the obvious pattern matches this comment too, and the old version
//! excluded itself only by accident of how the line happened to end.)
//!
//! Identity lives one level up, in `src/assets/handle.zig`, because `Uuid` comes from the `utils`
//! module — a named import, and therefore not reachable from here. `Registry` and `Manifest` sit up
//! there with it; the build reaches those through `asset_tool` rather than by importing them.
//!
//! Formats only — *producing* artifacts is not here. The build system already has the right
//! primitives for that (`addRunArtifact` for shaders, `addCopyFile` for textures, atlases, scenes and tilemaps), each cached
//! per-artifact for free; see `build/assets/assets.zig`.

const kind = @import("kind.zig");
const spec = @import("spec.zig");
const artifact_path = @import("artifact_path.zig");

pub const shader = @import("shader.zig");
pub const texture = @import("texture.zig");
/// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
pub const atlas = @import("atlas.zig");
/// Authored entities: the (empty) metadata, the envelope and the entities' names. Their components
/// are `engine.scene`'s.
pub const scene = @import("scene.zig");
/// One entity's components without a place: a scene file of one entity. Only the (empty) metadata.
pub const prefab = @import("prefab.zig");
/// A grid of atlas sprites, with a palette and per-tile solidity.
pub const tilemap = @import("tilemap.zig");

/// The generated manifest's filename. A single definition because three places must agree: the
/// build names the `Run` output, the installer names the installed file, and the runtime joins it
/// onto the asset root. It was a free literal in all three.
pub const manifest_file_name = "manifest.json";

/// A sanity bound on reading a registry or an atlas layout — small, hand-authored or
/// exporter-written files. One constant because the build reads `registry.json` at configure time
/// and `asset_tool` reads the same file at make time; `format/` is the only place both can see.
pub const max_source_bytes = 16 * 1024 * 1024;

pub const Kind = kind.Kind;
pub const MetaData = kind.MetaData;

pub const AssetSpec = spec.AssetSpec;
pub const nameFromSourcePath = spec.nameFromSourcePath;

// Only the dispatcher and the atlas-page rule are exported. The per-kind variants are private to
// `artifact_path.zig`, so `artifactPath` is literally the single way in.
pub const artifactPath = artifact_path.artifactPath;
pub const atlasPagePath = artifact_path.atlasPagePath;

// Every file with tests, named. A `pub const` re-export does not make a file's tests collected — see
// the root `CLAUDE.md` — so relying on `pub const atlas` would leave `atlas.zig` covered only by
// accident of `kind.zig` importing it.
test {
    _ = @import("artifact_path.zig");
    _ = @import("spec.zig");
    _ = @import("atlas.zig");
    _ = @import("tilemap.zig");
    _ = @import("scene.zig");
}
