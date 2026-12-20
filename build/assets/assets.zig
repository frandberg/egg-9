//! The asset build graph: a registry's artifacts, its manifest, its generated names and its
//! `asset-reg` command.
//!
//! Its `pub` declarations have two audiences. A project's build sees `Tools`, `registryCommand` and
//! `assetNames`, which `build.zig`'s `assets` namespace re-exports and which are supported downstream.
//! `artifact_names`, `manifest_file_name`, `createArtifacts` and `createManifest` are `pub` only
//! because `app/install.zig` and `internal/modules.zig` import this file by relative path and Zig has
//! no friend visibility; `build.zig` does not re-export them.

const std = @import("std");

// By relative path: build.zig's own compilation has no named modules, only files whose imports are
// all `std` — `src/assets/format/` and nothing else of `src/assets/`. `Registry` and `Manifest` are
// reached through the `asset_registry` executable instead (`build/CLAUDE.md`).
const format = @import("../../src/assets/format/format.zig");
const shaders = @import("../internal/shaders.zig");

/// A registry entry minus its identity: the shape `readRegistry` gives the build.
const AssetSpec = format.AssetSpec;

/// The names of egg-9's build tools: the pipeline's, and the fingerprint a game library is built with
/// (`internal/fingerprint.zig`). Each is its executable's name, installed beside the editor, and the
/// option a project's build takes its path by (`-Dmr_glsl=…`, `project.zig`), which the editor is
/// told by its build (`editor/build.zig`) — so the three cannot disagree.
pub const artifact_names = struct {
    pub const shader_compiler = "mr_glsl";
    pub const shader_converter = "spirv_cross";
    pub const asset_registry = "asset_registry";
    pub const asset_baker = "asset_baker";
    pub const fingerprint = "fingerprint";
    /// darwin-zig's two tools, which generate the bindings the platform's modules are built on.
    pub const darwin_extractor = "apple-api";
    pub const darwin_generator = "darwin-zig-generator";
};

/// The generated manifest's filename, forwarded from `format/` so `install.zig` needs only this
/// file to reach it.
pub const manifest_file_name = format.manifest_file_name;

/// The build-time executables the asset pipeline drives, each as the path of the executable a step
/// runs. Each function below takes only the tools it uses, not this bundle.
pub const Tools = struct {
    shader_compiler: std.Build.LazyPath,
    /// SPIR-V into the Metal Shading Language: each shader's MSL beside its SPIR-V.
    shader_converter: std.Build.LazyPath,
    /// Everything in the pipeline that needs an asset's uuid: editing `registry.json`, rendering
    /// `manifest.json`, generating the asset-name constants.
    asset_registry: std.Build.LazyPath,
    /// Turning a source into an artifact of another shape: a TrueType face into a font's page and
    /// layout, a glTF model into a mesh's layout, buffer and pages, or a collision mesh's layout and
    /// buffer.
    asset_baker: std.Build.LazyPath,
};

/// The directory every asset `source_path` is relative to: the one `registry.json` lives in.
///
/// One anchor, derived rather than configured: `AssetInfo` names no asset tree beside the registry,
/// the tool takes no `--source-root`, and the path typed into `asset-reg add` is the path stored.
fn anchor(registry_path: []const u8) []const u8 {
    return std.fs.path.dirname(registry_path) orelse ".";
}

/// A step that runs the registry tool on `registry_path` with whatever follows `--` on the command
/// line — a project's `asset-reg`, run with the editor's tools:
///
///     egg9 build . asset-reg -- add --texture=textures/hero.png --color-space=srgb
///     egg9 build . asset-reg -- remove --name=hero
///     egg9 build . asset-reg -- list
///
/// The `--` is required: only what follows it is passed through, and anything else on the line is
/// read as a step name or rejected as an unknown build option. The step runs every time — it writes
/// a committed source file — with its output on the terminal, and depends only on the tool. Keep it out of the default build: the artifact graph is read from `registry.json` at
/// configure time, so an asset added is seen by the next `zig build`.
pub fn registryCommand(
    b: *std.Build,
    asset_registry: std.Build.LazyPath,
    registry_path: []const u8,
) *std.Build.Step {
    const run = std.Build.Step.Run.create(b, "run asset_registry");
    run.addFileArg(asset_registry);
    // Runs every time, and with its stdio inherited, which `list` and `add`'s echo need.
    run.has_side_effects = true;

    // The user's arguments lead, so the subcommand stays the first one the tool sees; clap's
    // order-independence is what makes appending `--registry=` after them safe.
    run.addPassthruArgs();
    run.addPrefixedFileArg("--registry=", b.path(registry_path));

    return &run.step;
}

/// Reads `registry.json` at configure time so the artifact graph can be built from its contents.
///
/// As `[]AssetSpec` with `ignore_unknown_fields`, which drops each entry's `uuid`: a typed view of the
/// file that never handles an identity (`build/CLAUDE.md`).
///
/// A plain file read, not a `LazyPath`: `LazyPath.getPath`/`getPath4` are make-phase-only, and this
/// is a checked-in source file, not a generated one. Panics on failure — a malformed registry is a
/// build-script error, not a recoverable condition.
fn readRegistry(b: *std.Build, registry_path: []const u8) []const AssetSpec {
    const io = b.graph.io;
    // Zig 0.17 caches the configure phase, so a file read here must be declared, or an edit to it
    // leaves a stale artifact graph — `asset-reg -- add` would appear to do nothing.
    b.dependOnFileContents(b.path(registry_path));
    const bytes = b.root.root_dir.handle.readFileAlloc(io, registry_path, b.allocator, .limited(format.max_source_bytes)) catch |err| {
        std.debug.panic("failed to read asset registry '{s}': {t}", .{ registry_path, err });
    };
    return std.json.parseFromSliceLeaky([]AssetSpec, b.allocator, bytes, .{
        .ignore_unknown_fields = true,
    }) catch |err| {
        std.debug.panic("failed to parse asset registry '{s}': {t}", .{ registry_path, err });
    };
}

/// Fails `merged` with a message: every artifact, and each step installing them or naming them in a
/// manifest. For a source read at configure time that cannot be read or used — the configure itself
/// succeeds, so a step needing no artifact still runs: `asset-reg` repointing the entry, `zig build -l`.
/// The configure is not cached while it fails, so the next build reads the source again.
fn failArtifacts(b: *std.Build, merged: *std.Build.Step.WriteFile, comptime fmt: []const u8, args: anytype) void {
    merged.step.dependOn(&b.addFail(b.fmt(fmt, args)).step);
    b.graph.poisonCache();
}

/// Reads an atlas entry's layout file at configure time, for the one thing the build must know
/// about it: which page image to install beside the layout. Declared as `readRegistry`'s read is;
/// null, and `merged` failed, for a layout that cannot be read or parsed.
fn readAtlasLayout(b: *std.Build, merged: *std.Build.Step.WriteFile, registry_path: []const u8, source_path: []const u8) ?format.AtlasLayout {
    const path = b.pathJoin(&.{ anchor(registry_path), source_path });
    const io = b.graph.io;
    const bytes = b.root.root_dir.handle.readFileAlloc(io, path, b.allocator, .limited(format.max_source_bytes)) catch |err| {
        failArtifacts(b, merged, "failed to read atlas layout '{s}': {t}", .{ path, err });
        return null;
    };
    b.dependOnFileContents(b.path(path));
    return format.AtlasLayout.parse(b.allocator, bytes) catch |err| {
        failArtifacts(b, merged, "failed to parse atlas layout '{s}': {t}", .{ path, err });
        return null;
    };
}

/// The files a model names beside it — its buffers and images — read from the model at configure
/// time, relative to the registry's directory: what its bake reads besides the model, so each is an
/// input of the bake's `Run`. Declared as `readRegistry`'s read is; none, and `merged` failed, for a
/// model that cannot be read or names its files wrongly.
fn readModelFiles(b: *std.Build, merged: *std.Build.Step.WriteFile, registry_path: []const u8, source_path: []const u8) []const []const u8 {
    const path = b.pathJoin(&.{ anchor(registry_path), source_path });
    const bytes = b.root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(format.gltf.max_model_bytes)) catch |err| {
        failArtifacts(b, merged, "failed to read model '{s}': {t}", .{ path, err });
        return &.{};
    };
    b.dependOnFileContents(b.path(path));
    const names = format.gltf.findExternalFiles(b.allocator, bytes) catch |err| {
        failArtifacts(b, merged, "model '{s}': {t}", .{ path, err });
        return &.{};
    };
    const directory = std.fs.path.dirname(path) orelse ".";
    const paths = b.allocator.alloc([]const u8, names.len) catch @panic("OOM");
    for (paths, names) |*file, name| file.* = b.pathJoin(&.{ directory, name });
    return paths;
}

/// Parses a source of one of our own formats at configure time — a tilemap, a rig, a rig clip — so a
/// malformed one fails `merged` with the format's own error name rather than failing the app at load.
/// Each format is pure `std` (`format/Tilemap.zig`, `Rig.zig`, `RigClip.zig`), which is what lets the
/// build check it at all — unlike a scene, whose format is the engine's. What a file names by uuid —
/// a tilemap's or a rig's atlas, a clip's rig — is not resolved here: the build never handles a uuid,
/// so a clip is checked against its rig by `asset_registry names`, which has them.
fn checkSource(b: *std.Build, merged: *std.Build.Step.WriteFile, registry_path: []const u8, source_path: []const u8, comptime Format: type, comptime what: []const u8) void {
    const path = b.pathJoin(&.{ anchor(registry_path), source_path });
    const bytes = b.root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(format.max_source_bytes)) catch |err| {
        return failArtifacts(b, merged, "failed to read " ++ what ++ " '{s}': {t}", .{ path, err });
    };
    b.dependOnFileContents(b.path(path));
    _ = Format.parse(b.allocator, bytes) catch |err| {
        return failArtifacts(b, merged, what ++ " '{s}' is malformed: {t}", .{ path, err });
    };
}

/// Adds every registry entry's artifact to `merged`, at the path `manifest.json` will name it.
///
/// Plain build primitives, one per entry: a shader a `Run` of the compiler and one of the converter,
/// a texture, a font, a mesh, a collision mesh and a sound one of the baker, anything else an
/// `addCopyFile` of the source.
/// Each is cached per artifact by the build system itself, so editing one shader recompiles that shader alone, and `registry.json` is an
/// input to none of them (`build/CLAUDE.md`).
fn addArtifacts(
    b: *std.Build,
    merged: *std.Build.Step.WriteFile,
    shader_compiler: std.Build.LazyPath,
    shader_converter: std.Build.LazyPath,
    asset_baker: std.Build.LazyPath,
    registry_path: []const u8,
    specs: []const AssetSpec,
    optimize: std.builtin.OptimizeMode,
) void {
    for (specs) |spec| {
        // The same function `asset_registry` writes these paths into manifest.json with, so the two
        // can't drift.
        const artifact_path = format.makeArtifactPath(b.allocator, std.meta.activeTag(spec.metadata), spec.source_path) catch @panic("OOM");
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
                // Its MSL beside it, for the Metal backend (`format.makeShaderMslPath`).
                const msl_path = format.makeShaderMslPath(b.allocator, artifact_path) catch @panic("OOM");
                const msl = shaders.convertShader(b, shader_converter, spirv, shader_metadata.stage, shader_metadata.entry_point, std.fs.path.basename(msl_path));
                _ = merged.addCopyFile(msl, msl_path);
            },
            // Baked, not copied: the image becomes an `asset.TextureImage`, its texels and mip levels
            // ready to upload, so a load decodes nothing.
            .texture => |texture_metadata| {
                const baked = addTextureBake(b, asset_baker, spec.source_path, source, texture_metadata.color_space, texture_metadata.mipmaps, texture_metadata.compression, null, std.fs.path.basename(artifact_path));
                _ = merged.addCopyFile(baked, artifact_path);
            },
            // Copied as authored: its format belongs to `engine.scene`, which the build cannot import,
            // so the contents are checked where they are read — see `format/scene.zig`.
            .scene => _ = merged.addCopyFile(source, artifact_path),
            // A scene file of its entities, copied as authored for the same reason.
            .prefab => _ = merged.addCopyFile(source, artifact_path),
            // `engine.animation`'s format, copied as authored for the same reason — see
            // `format/animator.zig`.
            .animator => _ = merged.addCopyFile(source, artifact_path),
            // Checked, then copied as authored.
            .tilemap => {
                checkSource(b, merged, registry_path, spec.source_path, format.Tilemap, "tilemap");
                _ = merged.addCopyFile(source, artifact_path);
            },
            .rig => {
                checkSource(b, merged, registry_path, spec.source_path, format.Rig, "rig");
                _ = merged.addCopyFile(source, artifact_path);
            },
            .rig_clip => {
                checkSource(b, merged, registry_path, spec.source_path, format.RigClip, "rig clip");
                _ = merged.addCopyFile(source, artifact_path);
            },
            // Its layout copied, the page image the layout names baked beside it, and the page's normal
            // map if the entry names one, baked linear. Each page is mipped only as deep as the
            // layout's padding allows, so the layout is an input of its bake.
            .atlas => |atlas_metadata| {
                _ = merged.addCopyFile(source, artifact_path);

                const layout = readAtlasLayout(b, merged, registry_path, spec.source_path) orelse continue;
                // `makePagePath` is the one definition of "the page sits beside its layout", and
                // `makeAtlasPagePath` of what its baked page is named — the runtime loader derives
                // the page the same way, from the same function.
                const Page = struct { image: ?[]const u8, color_space: format.texture.ColorSpace };
                const pages = [_]Page{
                    .{ .image = layout.meta.image, .color_space = atlas_metadata.color_space },
                    .{ .image = atlas_metadata.normal_map, .color_space = .linear },
                };
                for (pages) |page| {
                    const image = page.image orelse continue;
                    const page_source = format.makePagePath(b.allocator, spec.source_path, image) catch @panic("OOM");
                    const page_artifact = format.makeAtlasPagePath(b.allocator, artifact_path, image) catch @panic("OOM");
                    const baked = addTextureBake(
                        b,
                        asset_baker,
                        page_source,
                        b.path(b.pathJoin(&.{ anchor(registry_path), page_source })),
                        page.color_space,
                        atlas_metadata.mipmaps,
                        atlas_metadata.compression,
                        source,
                        std.fs.path.basename(page_artifact),
                    );
                    _ = merged.addCopyFile(baked, page_artifact);
                }
            },
            // Baked, not copied: the TrueType face becomes a layout and the page it names, both
            // outputs of one cached `Run`, so editing the face or its metadata re-bakes that font
            // alone. The build names the page and tells the baker, so the layout and the file beside
            // it agree by construction (`makeFontPageName`, `makePagePath`).
            .font => |font_metadata| {
                const page_name = format.makeFontPageName(b.allocator, spec.source_path) catch @panic("OOM");
                const bake = std.Build.Step.Run.create(b, b.fmt("run asset_baker font ({s})", .{spec.source_path}));
                bake.addFileArg(asset_baker);
                bake.addArg("font");
                bake.addPrefixedFileArg("--source=", source);
                bake.addArg(b.fmt("--bake-size={d}", .{font_metadata.bake_size}));
                bake.addArg(b.fmt("--distance-range={d}", .{font_metadata.distance_range}));
                bake.addArg(b.fmt("--charset={t}", .{font_metadata.charset}));
                bake.addArg(b.fmt("--page-name={s}", .{page_name}));
                const layout = bake.addPrefixedOutputFileArg("--layout=", std.fs.path.basename(artifact_path));
                const page = bake.addPrefixedOutputFileArg("--page=", page_name);
                _ = merged.addCopyFile(layout, artifact_path);
                _ = merged.addCopyFile(page, format.makePagePath(b.allocator, artifact_path, page_name) catch @panic("OOM"));
            },
            // Baked, not copied: the model becomes a layout, its buffer and its pages, which the baker
            // names after the source's stem (`meshName`) and writes into a directory of the `Run`'s own,
            // copied into the layout's. Every file the model names beside it is an input of the `Run`
            // too, so a changed buffer or image re-bakes it.
            .mesh => |mesh_metadata| {
                const bake = std.Build.Step.Run.create(b, b.fmt("run asset_baker mesh ({s})", .{spec.source_path}));
                bake.addFileArg(asset_baker);
                bake.addArg("mesh");
                bake.addPrefixedFileArg("--source=", source);
                bake.addArg(b.fmt("--name={s}", .{format.meshName(spec.source_path)}));
                bake.addArg(b.fmt("--max-simplified-levels={d}", .{mesh_metadata.max_simplified_levels}));
                if (!mesh_metadata.clusters) bake.addArg("--no-clusters");
                for (readModelFiles(b, merged, registry_path, spec.source_path)) |file| bake.addFileInput(b.path(file));
                const baked = bake.addOutputDirectoryArg2("mesh", .{ .prefix = "--out-dir=" });
                _ = merged.addCopyDirectory(baked, std.fs.path.dirname(artifact_path).?, .{});
            },
            // The same model's triangles alone, as a mesh is baked: a layout and its buffer, named after
            // the stem, the files the model names inputs too.
            .collision_mesh => {
                const bake = std.Build.Step.Run.create(b, b.fmt("run asset_baker collision-mesh ({s})", .{spec.source_path}));
                bake.addFileArg(asset_baker);
                bake.addArg("collision-mesh");
                bake.addPrefixedFileArg("--source=", source);
                bake.addArg(b.fmt("--name={s}", .{format.meshName(spec.source_path)}));
                for (readModelFiles(b, merged, registry_path, spec.source_path)) |file| bake.addFileInput(b.path(file));
                const baked = bake.addOutputDirectoryArg2("collision_mesh", .{ .prefix = "--out-dir=" });
                _ = merged.addCopyDirectory(baked, std.fs.path.dirname(artifact_path).?, .{});
            },
            // Baked, not copied: the WAV or Ogg Vorbis file becomes an `asset.SoundClip`, its frames at
            // 16 bits, so a load decodes nothing.
            .sound => {
                const bake = std.Build.Step.Run.create(b, b.fmt("run asset_baker sound ({s})", .{spec.source_path}));
                bake.addFileArg(asset_baker);
                bake.addArg("sound");
                bake.addPrefixedFileArg("--source=", source);
                const baked = bake.addPrefixedOutputFileArg("--out=", std.fs.path.basename(artifact_path));
                _ = merged.addCopyFile(baked, artifact_path);
            },
        }
    }
}

/// One image baked into a texture by `asset_baker texture`, a cached `Run` of its own: `source_path`
/// names it in the step, `atlas` is the layout it is a page of, if it is one.
fn addTextureBake(
    b: *std.Build,
    asset_baker: std.Build.LazyPath,
    source_path: []const u8,
    source: std.Build.LazyPath,
    color_space: format.texture.ColorSpace,
    mipmaps: bool,
    compression: format.texture.Compression,
    atlas: ?std.Build.LazyPath,
    out_name: []const u8,
) std.Build.LazyPath {
    const bake = std.Build.Step.Run.create(b, b.fmt("run asset_baker texture ({s})", .{source_path}));
    bake.addFileArg(asset_baker);
    bake.addArg("texture");
    bake.addPrefixedFileArg("--source=", source);
    bake.addArg(b.fmt("--color-space={t}", .{color_space}));
    bake.addArg(b.fmt("--compression={t}", .{compression}));
    if (!mipmaps) bake.addArg("--no-mipmaps") else if (atlas) |layout| bake.addPrefixedFileArg("--atlas=", layout);
    return bake.addPrefixedOutputFileArg("--out=", out_name);
}

/// A single directory holding every artifact (`shaders/<name>.spv`, `textures/<name>`,
/// `atlases/<name>`, `scenes/<name>`, `tilemaps/<name>`, `prefabs/<name>`, `fonts/<stem>.json`,
/// `meshes/<stem>.json`, `collision_meshes/<stem>.json`, `sounds/<stem>.sound`, `animators/<name>`,
/// `rigs/<name>` and `rig_clips/<name>`, and their pages and buffers), for `install.zig` to
/// install or to point a manifest at.
///
/// **`manifest.json` is not in here.** A default build names these artifacts by this
/// directory's absolute path, and a `WriteFile` directory's path *is* a digest of its contents — a
/// manifest living inside it would change the hash it is trying to name.
pub fn createArtifacts(
    b: *std.Build,
    shader_compiler: std.Build.LazyPath,
    shader_converter: std.Build.LazyPath,
    asset_baker: std.Build.LazyPath,
    registry_path: []const u8,
    optimize: std.builtin.OptimizeMode,
) std.Build.LazyPath {
    const merged = b.addWriteFiles();
    addArtifacts(b, merged, shader_compiler, shader_converter, asset_baker, registry_path, readRegistry(b, registry_path), optimize);
    return merged.getDirectory();
}

/// Renders `manifest.json`, the only asset file a shipped build needs.
///
/// `artifact_root` decides how the paths inside it read. A packaged build passes `null` and gets
/// relative paths, resolved at startup against the installed asset directory. A default build
/// passes `createArtifacts`' directory and gets absolute ones, because it installs this file
/// *without* copying the artifacts next to it.
///
/// Passing the directory as a `Run` argument is safe only because it is a `WriteFile` directory:
/// `addPrefixedDirectoryArg` hashes the resolved path *string*, never the directory's contents, and a
/// `WriteFile` directory's path is its content digest. A `Run` pointed at a *source* tree the same way
/// never re-runs.
pub fn createManifest(
    b: *std.Build,
    asset_registry: std.Build.LazyPath,
    registry_path: []const u8,
    artifact_root: ?std.Build.LazyPath,
) std.Build.LazyPath {
    const run = std.Build.Step.Run.create(b, "run asset_registry (manifest)");
    run.addFileArg(asset_registry);
    run.addArg("manifest");
    run.addPrefixedFileArg("--registry=", b.path(registry_path));
    if (artifact_root) |root| run.addPrefixedDirectoryArg("--artifact-root=", root);
    return run.addPrefixedOutputFileArg("--output=", format.manifest_file_name);
}

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Each atlas's sprites are named too, and each scene's tagged entities. Referencing an asset by name
/// means renaming or deleting it breaks the build, rather than failing with `AssetNotFound` at run
/// time. The file is rendered by `asset_registry`, which has the uuids.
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
    asset_registry: std.Build.LazyPath,
    registry_path: []const u8,
) std.Build.LazyPath {
    const run = std.Build.Step.Run.create(b, "run asset_registry (names)");
    run.addFileArg(asset_registry);
    // Run on every build, writing its output only when the bytes differ: a side-effecting `Run`'s
    // output directory is keyed on its string arguments alone, so the file stays at one path while
    // its bytes do, and the compiles importing it — keyed on the path as well as the bytes — stay
    // cached when an asset edit changes no name. The two strings below are that key: the project, by
    // its registry, and the tool, by its path.
    run.has_side_effects = true;
    run.addArg("names");
    run.addArg(b.fmt("--key={s}|{s}", .{ b.root.joinString(b.allocator, registry_path) catch @panic("OOM"), asset_registry.getDisplayName() }));
    run.addPrefixedFileArg("--registry=", b.path(registry_path));

    // Each atlas layout and each scene's, prefab's, animator's, rig's and rig clip's source is passed
    // as a *file* argument, not resolved by the tool from the anchor: that makes it a content-hashed
    // input of this `Run`, so editing a layout, retagging an entity, renaming a parameter or a bone
    // regenerates the constants — and checks each clip against its rig again.
    for (readRegistry(b, registry_path)) |spec| {
        const source = b.path(b.pathJoin(&.{ anchor(registry_path), spec.source_path }));
        switch (spec.metadata) {
            .atlas => {
                run.addArg(b.fmt("--atlas={s}", .{spec.name}));
                run.addPrefixedFileArg("--atlas-source=", source);
            },
            .scene => |scene| {
                run.addArg(b.fmt("--scene={s}", .{spec.name}));
                run.addPrefixedFileArg("--scene-source=", source);
                // Its collections file too, when it has one: editing a collection regenerates them.
                if (scene.collections) |collections| {
                    run.addArg(b.fmt("--collections={s}", .{spec.name}));
                    run.addPrefixedFileArg("--collections-source=", b.path(b.pathJoin(&.{ anchor(registry_path), collections })));
                }
            },
            .prefab => {
                run.addArg(b.fmt("--prefab={s}", .{spec.name}));
                run.addPrefixedFileArg("--prefab-source=", source);
            },
            .animator => {
                run.addArg(b.fmt("--animator={s}", .{spec.name}));
                run.addPrefixedFileArg("--animator-source=", source);
            },
            .rig => {
                run.addArg(b.fmt("--rig={s}", .{spec.name}));
                run.addPrefixedFileArg("--rig-source=", source);
            },
            .rig_clip => {
                run.addArg(b.fmt("--rig-clip={s}", .{spec.name}));
                run.addPrefixedFileArg("--rig-clip-source=", source);
            },
            else => {},
        }
    }

    return run.addPrefixedOutputFileArg("--output=", "asset_names.zig");
}
