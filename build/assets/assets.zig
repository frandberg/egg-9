const std = @import("std");

// Imported by relative path rather than as a named build-system module: build.zig's own
// compilation can't have a named "asset" module injected into it (modules only exist once
// `build()` runs and constructs them), but a file whose own imports are all `std` can be
// `@import`ed directly.
//
// This works for `src/assets/format/` and *only* for it. The rest of `src/assets/` imports `utils`
// for the uuid generic, so `Registry` and `Manifest` are unreachable from here — the build drives
// them through the `asset_registry` executable instead, which is what keeps one definition of every
// format rather than a second, untyped one written in `std.json.Value` calls.
//
// Only the *formats* are shared this way. Producing artifacts is not — the build system already
// has the right primitives for every kind (`addRunArtifact` of a tool for shaders and fonts,
// `addCopyFile` for the rest), each cached per-artifact for free, so wrapping them in a shared
// routine would only mean re-implementing that caching by hand.
const format = @import("../../src/assets/format/format.zig");
const shaders = @import("../internal/shaders.zig");

/// Private: nothing outside this file declares specs any more. It survives only as the shape
/// `readRegistry` gives the build — a registry entry minus its identity.
const AssetSpec = format.AssetSpec;

/// Registry and atlas-layout files are small; this is a sanity bound, not a real limit. Shared with
/// `asset_registry`, which bounds reads of the same `registry.json` at make time — `format/` is pure
/// `std`, so both sides can see one constant.
const max_source_bytes = format.max_source_bytes;

// ---------------------------------------------------------------------------------------------
// Internal to the build: `install.zig` and `internal/modules.zig` reach these by relative import.
// They are `pub` only because Zig has no friend visibility, and `build.zig` deliberately does not
// re-export them — see its `assets` namespace for what a consumer actually gets.
// ---------------------------------------------------------------------------------------------

/// The names the pipeline's executables are installed under.
///
/// Shared between where they are created (`internal/modules.zig`) and where a consumer looks them
/// up (`Tools.get`). `Dependency.artifact` resolves a name at build time and panics if it is wrong,
/// and `Tools.get` has no in-tree caller so Zig never even analyses it — a rename would have broken
/// downstream silently, with nothing in this repo to catch it.
pub const artifact_names = struct {
    pub const shader_compiler = "mr_glsl";
    pub const asset_registry = "asset_registry";
    pub const asset_baker = "asset_baker";
};

/// The generated manifest's filename, forwarded from `format/` so `install.zig` needs only this
/// file to reach it.
pub const manifest_file_name = format.manifest_file_name;

/// The build-time executables the asset pipeline drives, as a bundle.
///
/// The functions below take the tools each one uses rather than this struct — a signature that asked
/// for all of them would declare dependencies its body does not have, and `createArtifacts` would
/// look as though the asset graph needed the registry tool. `Tools` is what `Tools.get` hands a
/// consumer and what `AssetInfo` carries, which is where holding the pair together earns its keep.
pub const Tools = struct {
    shader_compiler: *std.Build.Step.Compile,
    /// Everything in the pipeline that needs an asset's uuid: editing `registry.json`, rendering
    /// `manifest.json`, generating the asset-name constants.
    asset_registry: *std.Build.Step.Compile,
    /// Turning a source into an artifact of another shape: a TrueType face into a font's page and
    /// layout.
    asset_baker: *std.Build.Step.Compile,

    /// The tools as published by an egg-9 dependency, so a consumer needn't know which artifacts
    /// the asset pipeline needs or what they're called:
    /// ```zig
    /// const egg9 = b.dependency("egg_9", .{ .target = target, .optimize = optimize });
    /// const tools = assets.Tools.get(egg9);
    /// ```
    /// `Dependency.artifact` panics with the list of available artifacts if one is missing, which
    /// is a better failure than anything this could add.
    pub fn get(dep: *std.Build.Dependency) Tools {
        return .{
            .shader_compiler = dep.artifact(artifact_names.shader_compiler),
            .asset_registry = dep.artifact(artifact_names.asset_registry),
            .asset_baker = dep.artifact(artifact_names.asset_baker),
        };
    }
};

/// The directory every asset `source_path` is relative to: the one `registry.json` lives in.
///
/// One anchor, derived rather than configured. It is why `AssetInfo` no longer carries the asset
/// tree as a second path and why the tool needs no `--source-root`: the path you type into
/// `asset-reg add` is the path stored in the registry, with nothing in between.
fn anchor(registry_path: []const u8) []const u8 {
    return std.fs.path.dirname(registry_path) orelse ".";
}

// ---------------------------------------------------------------------------------------------
// The consumer surface: re-exported by `build.zig` and supported downstream.
// ---------------------------------------------------------------------------------------------

/// A step that runs the registry tool with whatever follows `--` on the command line:
///
///     zig build asset-reg -- add --texture=textures/hero.png --color-space=srgb
///     zig build asset-reg -- remove --name=hero
///     zig build asset-reg -- list
///
/// Going through `zig build` is deliberate, not a concession: it is the ecosystem-normal shape for
/// a dev tool — `npm run x -- args`, `cargo run --bin x -- args`, `./gradlew x` — and the only
/// established one in Zig, since build steps are the sole entry point the toolchain offers. The
/// known escape hatch is a committed wrapper (`gradlew`, `mvnw`, Rails binstubs); it buys little
/// here, and this repo has no committed scripts.
///
/// `--` is forced, not chosen: only what follows it is passed through (`addPassthruArgs`), and
/// anything else on the line is read as a step name or rejected as an unknown build option. `npm`
/// and `cargo` carry the same separator for the same reason.
///
/// `has_side_effects = true`, because it writes a committed source file and must run every time.
/// That is also what makes stdio `.inherit`, which is what lets `list` and `add`'s echo reach the
/// terminal. Unlike the `manifest` and `names` runs there is nothing here to cache — the command is
/// imperative and its output *is* the side effect.
///
/// Deliberately not wired into the default build, and it depends only on the tool compiling, so it
/// does not drag in the app.
pub fn registryCommand(
    b: *std.Build,
    asset_registry: *std.Build.Step.Compile,
    registry_path: []const u8,
) *std.Build.Step {
    const run = b.addRunArtifact(asset_registry);
    run.has_side_effects = true;

    // The user's arguments lead, so the subcommand stays the first one the tool sees; clap's
    // order-independence is what makes appending `--registry=` after them safe.
    run.addPassthruArgs();
    run.addPrefixedFileArg("--registry=", b.path(registry_path));

    return &run.step;
}

/// Reads `registry.json` at configure time so the artifact graph can be built from its contents.
///
/// As `[]AssetSpec`, not a registry: `AssetSpec` is precisely a registry entry minus its `uuid`, so
/// `ignore_unknown_fields` drops that key and the build gets a typed view of the file without ever
/// handling an identity. One struct, two readers — there is deliberately no build-local copy of the
/// entry shape, and nothing here depends on `Uuid`.
///
/// A plain file read, not a `LazyPath`: `LazyPath.getPath`/`getPath4` are make-phase-only, and this
/// is a real checked-in source file, not a generated one. Panics on failure — a malformed registry
/// is a build-script error, not a recoverable condition.
fn readRegistry(b: *std.Build, registry_path: []const u8) []const AssetSpec {
    const io = b.graph.io;
    // Zig 0.17 caches the configure phase, so a file read here must be declared or an edit to it
    // would leave a stale artifact graph — `asset-reg -- add` would appear to do nothing.
    b.dependOnFileContents(b.path(registry_path));
    const bytes = b.root.root_dir.handle.readFileAlloc(io, registry_path, b.allocator, .limited(max_source_bytes)) catch |err| {
        std.debug.panic("failed to read asset registry '{s}': {t}", .{ registry_path, err });
    };
    return std.json.parseFromSliceLeaky([]AssetSpec, b.allocator, bytes, .{
        .ignore_unknown_fields = true,
    }) catch |err| {
        std.debug.panic("failed to parse asset registry '{s}': {t}", .{ registry_path, err });
    };
}

/// Reads an atlas entry's layout file at configure time, for the one thing the build must know
/// about it: which page image to install beside the layout. Same rationale as `readRegistry` — a
/// real checked-in source file, read directly, panicking because a malformed one is a build-script
/// error rather than a recoverable condition.
fn readAtlasLayout(b: *std.Build, registry_path: []const u8, source_path: []const u8) format.AtlasLayout {
    const path = b.pathJoin(&.{ anchor(registry_path), source_path });
    const io = b.graph.io;
    b.dependOnFileContents(b.path(path));
    const bytes = b.root.root_dir.handle.readFileAlloc(io, path, b.allocator, .limited(max_source_bytes)) catch |err| {
        std.debug.panic("failed to read atlas layout '{s}': {t}", .{ path, err });
    };
    return format.AtlasLayout.parse(b.allocator, bytes) catch |err| {
        std.debug.panic("failed to parse atlas layout '{s}': {t}", .{ path, err });
    };
}

/// Parses a tilemap at configure time, so a malformed one fails `zig build` with the format's own
/// error name rather than failing the app at load. The format is pure `std` (`format/Tilemap.zig`),
/// which is what lets the build check it at all — unlike a scene, whose format is the engine's. The
/// sprite names are not checked here: that needs the atlas's layout, and a tilemap names its atlas by
/// uuid, which only the registry tool resolves.
fn checkTilemap(b: *std.Build, registry_path: []const u8, source_path: []const u8) void {
    const path = b.pathJoin(&.{ anchor(registry_path), source_path });
    b.dependOnFileContents(b.path(path));
    const bytes = b.root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(max_source_bytes)) catch |err| {
        std.debug.panic("failed to read tilemap '{s}': {t}", .{ path, err });
    };
    _ = format.Tilemap.parse(b.allocator, bytes) catch |err| {
        std.debug.panic("tilemap '{s}' is malformed: {t}", .{ path, err });
    };
}

/// Adds every registry entry's artifact to `merged`, at the path `manifest.json` will name it.
///
/// Deliberately plain build primitives, one per entry: a shader is an `addRunArtifact` of the
/// compiler, a font one of the baker, a texture an `addCopyFile` of the source. Both are cached per-artifact by the
/// build system itself, so editing one shader recompiles that shader and nothing else — no cache
/// bookkeeping of our own, and `registry.json` is never an input to any of them.
fn addArtifacts(
    b: *std.Build,
    merged: *std.Build.Step.WriteFile,
    shader_compiler: *std.Build.Step.Compile,
    asset_baker: *std.Build.Step.Compile,
    registry_path: []const u8,
    specs: []const AssetSpec,
    optimize: std.builtin.OptimizeMode,
) void {
    for (specs) |spec| {
        // The same function `asset_registry` writes these paths into manifest.json with, so the two
        // can't drift.
        const artifact_path = format.artifactPath(b.allocator, std.meta.activeTag(spec.metadata), spec.source_path) catch @panic("OOM");
        const source = b.path(b.pathJoin(&.{ anchor(registry_path), spec.source_path }));

        switch (spec.metadata) {
            .shader => |shader_metadata| {
                const spirv = shaders.compileShader(
                    b,
                    shader_compiler,
                    optimize,
                    source,
                    shader_metadata.stage,
                    std.fs.path.basename(artifact_path),
                    &.{},
                );
                _ = merged.addCopyFile(spirv, artifact_path);
            },
            // No processing yet, so the artifact is the source. When there is, it becomes another
            // tool invocation here.
            .texture => _ = merged.addCopyFile(source, artifact_path),
            // Copied as authored: its format belongs to `engine.scene`, which the build cannot import,
            // so the contents are checked where they are read — see `format/scene.zig`.
            .scene => _ = merged.addCopyFile(source, artifact_path),
            // A scene file of one entity, copied as authored for the same reason.
            .prefab => _ = merged.addCopyFile(source, artifact_path),
            // Checked, then copied as authored.
            .tilemap => {
                checkTilemap(b, registry_path, spec.source_path);
                _ = merged.addCopyFile(source, artifact_path);
            },
            // The one entry that installs more than one artifact: its layout, the page image the
            // layout names, and the page's normal map if the entry names one. Still one
            // `addCopyFile` each, still cached per-artifact.
            .atlas => |atlas_metadata| {
                _ = merged.addCopyFile(source, artifact_path);

                const layout = readAtlasLayout(b, registry_path, spec.source_path);
                // `pagePath` is the one definition of "the page sits beside its layout" — the
                // runtime loader derives the page the same way, from the same function.
                const pages = [_]?[]const u8{ layout.meta.image, atlas_metadata.normal_map };
                for (pages) |maybe_page| {
                    const page = maybe_page orelse continue;
                    const page_source = format.pagePath(b.allocator, spec.source_path, page) catch @panic("OOM");
                    const page_artifact = format.pagePath(b.allocator, artifact_path, page) catch @panic("OOM");
                    _ = merged.addCopyFile(b.path(b.pathJoin(&.{ anchor(registry_path), page_source })), page_artifact);
                }
            },
            // Baked, not copied: the TrueType face becomes a layout and the page it names, both
            // outputs of one cached `Run`, so editing the face or its metadata re-bakes that font
            // alone. The build names the page and tells the baker, so the layout and the file beside
            // it agree by construction (`fontPageName`, `pagePath`).
            .font => |font_metadata| {
                const page_name = format.fontPageName(b.allocator, spec.source_path) catch @panic("OOM");
                const bake = b.addRunArtifact(asset_baker);
                bake.addArg("font");
                bake.addPrefixedFileArg("--source=", source);
                bake.addArg(b.fmt("--bake-size={d}", .{font_metadata.bake_size}));
                bake.addArg(b.fmt("--distance-range={d}", .{font_metadata.distance_range}));
                bake.addArg(b.fmt("--charset={t}", .{font_metadata.charset}));
                bake.addArg(b.fmt("--page-name={s}", .{page_name}));
                const layout = bake.addPrefixedOutputFileArg("--layout=", std.fs.path.basename(artifact_path));
                const page = bake.addPrefixedOutputFileArg("--page=", page_name);
                _ = merged.addCopyFile(layout, artifact_path);
                _ = merged.addCopyFile(page, format.pagePath(b.allocator, artifact_path, page_name) catch @panic("OOM"));
            },
        }
    }
}

/// A single directory holding every artifact (`shaders/<name>.spv`, `textures/<name>`,
/// `atlases/<name>`, `scenes/<name>`, `tilemaps/<name>`, `prefabs/<name>`, `fonts/<stem>.json` and
/// their pages), for `install.zig` to install or to point a manifest at.
///
/// **`manifest.json` is deliberately not in here.** A default build names these artifacts by this
/// directory's absolute path, and a `WriteFile` directory's path *is* a digest of its contents — a
/// manifest living inside it would change the hash it is trying to name.
pub fn createArtifacts(
    b: *std.Build,
    shader_compiler: *std.Build.Step.Compile,
    asset_baker: *std.Build.Step.Compile,
    registry_path: []const u8,
    optimize: std.builtin.OptimizeMode,
) std.Build.LazyPath {
    const merged = b.addWriteFiles();
    addArtifacts(b, merged, shader_compiler, asset_baker, registry_path, readRegistry(b, registry_path), optimize);
    return merged.getDirectory();
}

/// Renders `manifest.json`, the only asset file a shipped build needs.
///
/// `artifact_root` decides how the paths inside it read. A packaged build passes `null` and gets
/// relative paths, resolved at startup against the installed asset directory. A default build
/// passes `createArtifacts`' directory and gets absolute ones, because it installs this file
/// *without* copying the artifacts next to it.
///
/// Passing the directory as a `Run` argument is safe here for a reason worth remembering:
/// `addPrefixedDirectoryArg` hashes only the resolved path *string*, never the directory's
/// contents — but a `WriteFile` directory's path already is its content digest. Pointing a `Run` at
/// a *source* tree the same way would silently never re-run.
pub fn createManifest(
    b: *std.Build,
    asset_registry: *std.Build.Step.Compile,
    registry_path: []const u8,
    artifact_root: ?std.Build.LazyPath,
) std.Build.LazyPath {
    const run = b.addRunArtifact(asset_registry);
    run.addArg("manifest");
    run.addPrefixedFileArg("--registry=", b.path(registry_path));
    if (artifact_root) |root| run.addPrefixedDirectoryArg("--artifact-root=", root);
    return run.addPrefixedOutputFileArg("--output=", format.manifest_file_name);
}

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. The rendering lives in `asset_registry` because it needs
/// the uuid; what lives here is deciding which layouts are inputs.
///
/// Returned as a `LazyPath` rather than a module so the caller decides where it lands:
/// ```zig
/// const asset_names = b.createModule(.{
///     .root_source_file = assets.assetNames(b, tools.asset_registry, registry_path),
///     .imports = &.{.{ .name = "asset", .module = asset_module }},
/// });
/// game_module.addImport("asset_names", asset_names);
/// app_module.addImport("asset_names", asset_names);
/// ```
/// Make it **one** module and import that wherever it is needed: two `addAnonymousImport`s of this
/// file are two modules with one root file, a compile error in any compilation reaching both. The
/// generated file does `@import("asset")`, so that import must be supplied — it is not inherited
/// from the importing module.
pub fn assetNames(
    b: *std.Build,
    asset_registry: *std.Build.Step.Compile,
    registry_path: []const u8,
) std.Build.LazyPath {
    const run = b.addRunArtifact(asset_registry);
    run.addArg("names");
    run.addPrefixedFileArg("--registry=", b.path(registry_path));

    // Each atlas layout is passed as a *file* argument, not resolved by the tool from the anchor:
    // that is what makes it a content-hashed input of this `Run`, so editing a layout regenerates
    // the sprite constants.
    //
    // Each scene's source the same way, for the same reason: renaming an entity in a scene
    // regenerates its constants, and breaks the build of whatever named the old one.
    for (readRegistry(b, registry_path)) |spec| {
        const source = b.path(b.pathJoin(&.{ anchor(registry_path), spec.source_path }));
        switch (spec.metadata) {
            .atlas => {
                run.addArg(b.fmt("--atlas={s}", .{spec.name}));
                run.addPrefixedFileArg("--layout=", source);
            },
            .scene => {
                run.addArg(b.fmt("--scene={s}", .{spec.name}));
                run.addPrefixedFileArg("--scene-source=", source);
            },
            else => {},
        }
    }

    return run.addPrefixedOutputFileArg("--output=", "asset_names.zig");
}
