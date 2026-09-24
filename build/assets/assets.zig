const std = @import("std");

// Imported by relative path rather than as a named build-system module: build.zig's own
// compilation can't have a named "asset" module injected into it (modules only exist once
// `build()` runs and constructs them), but a file whose own imports are all `std` can be
// `@import`ed directly.
//
// This works — for the whole module, not a hand-picked subset — because `src/assets/` is pure
// `std` by design. That is why `Registry`, `Manifest` and the artifact-path scheme are shared with
// the build graph here instead of being re-implemented. See `src/assets/root.zig`.
//
// Only the *formats* are shared this way. Producing artifacts is not — the build system already
// has the right primitives for both cases (`addRunArtifact` for shaders, `addCopyFile` for
// textures), each cached per-artifact for free, so wrapping them in a shared routine would only
// mean re-implementing that caching by hand.
const asset = @import("../../src/assets/root.zig");
const shaders = @import("../internal/shaders.zig");

pub const UpdateRegistry = @import("UpdateRegistry.zig");
pub const AssetSpec = UpdateRegistry.AssetSpec;

/// Owned by `UpdateRegistry` so the two readers of `registry.json` can't disagree on the bound.
const max_registry_bytes = UpdateRegistry.max_registry_bytes;

/// The build-time executables the asset pipeline drives.
pub const Tools = struct {
    shader_compiler: *std.Build.Step.Compile,

    /// The tools as published by an egg-9 dependency, so a consumer needn't know which artifacts
    /// the asset pipeline needs or what they're called:
    /// ```zig
    /// const egg9 = b.dependency("egg_9", .{ .target = target, .optimize = optimize });
    /// const tools = assets.Tools.get(egg9);
    /// ```
    /// `Dependency.artifact` panics with the list of available artifacts if one is missing, which
    /// is a better failure than anything this could add.
    pub fn get(dep: *std.Build.Dependency) Tools {
        return .{ .shader_compiler = dep.artifact("mr_glsl") };
    }
};

/// Reconciles Zig-declared `AssetSpec`s into `registry.json` — see `UpdateRegistry`. Returns the
/// step so the caller can name it; it is deliberately not wired into the default build.
pub fn updateRegistry(
    b: *std.Build,
    registry_path: []const u8,
    specs: []const AssetSpec,
) *std.Build.Step {
    return &UpdateRegistry.create(b, registry_path, specs).step;
}

/// Reads `registry.json` at configure time so the artifact graph can be built from its contents.
///
/// A plain file read, not a `LazyPath`: `LazyPath.getPath`/`getPath4` are make-phase-only, and
/// this is a real checked-in source file, not a generated one. Panics on failure — a malformed
/// registry is a build-script error, not a recoverable condition.
fn readRegistry(b: *std.Build, registry_path: []const u8) asset.Registry {
    const io = b.graph.io;
    const bytes = b.build_root.handle.readFileAlloc(io, registry_path, b.allocator, .limited(max_registry_bytes)) catch |err| {
        std.debug.panic("failed to read asset registry '{s}': {t}", .{ registry_path, err });
    };
    return asset.Registry.parse(b.allocator, bytes) catch |err| {
        std.debug.panic("failed to parse asset registry '{s}': {t}", .{ registry_path, err });
    };
}

/// Reads an atlas entry's layout file at configure time.
///
/// Needed twice over: the layout names the page image, which is a second artifact to install, and
/// it lists the frames the generated sprite constants come from. Same rationale as `readRegistry` —
/// a real checked-in source file, read directly, panicking because a malformed one is a build-script
/// error rather than a recoverable condition.
fn readAtlasLayout(b: *std.Build, source_root: []const u8, source_path: []const u8) asset.atlas {
    const path = b.pathJoin(&.{ source_root, source_path });
    const io = b.graph.io;
    const bytes = b.build_root.handle.readFileAlloc(io, path, b.allocator, .limited(max_registry_bytes)) catch |err| {
        std.debug.panic("failed to read atlas layout '{s}': {t}", .{ path, err });
    };
    return asset.atlas.parse(b.allocator, bytes) catch |err| {
        std.debug.panic("failed to parse atlas layout '{s}': {t}", .{ path, err });
    };
}

/// Where an atlas's page image sits, as a source path and as an artifact path.
///
/// `meta.image` is relative to the directory holding the layout — the rule Spine documents and this
/// family of formats follows — so the page keeps that relationship on both sides and the loader can
/// resolve it the same way at runtime without a second path scheme.
fn atlasPagePaths(b: *std.Build, entry: asset.Registry.Entry, layout_artifact_path: []const u8, image: []const u8) struct { source: []const u8, artifact: []const u8 } {
    const source_dir = std.fs.path.dirname(entry.source_path) orelse "";
    const artifact_dir = std.fs.path.dirname(layout_artifact_path) orelse "";
    return .{
        .source = b.pathJoin(&.{ source_dir, image }),
        .artifact = b.pathJoin(&.{ artifact_dir, image }),
    };
}

/// Adds every registry entry's artifact to `merged`, at the path `manifest.json` will name it.
///
/// Deliberately plain build primitives, one per entry: a shader is an `addRunArtifact` of the
/// compiler, a texture is an `addCopyFile` of the source. Both are cached per-artifact by the
/// build system itself, so editing one shader recompiles that shader and nothing else — no cache
/// bookkeeping of our own, and `registry.json` is never an input to any of them.
fn addArtifacts(
    b: *std.Build,
    merged: *std.Build.Step.WriteFile,
    tools: Tools,
    registry: asset.Registry,
    source_root: []const u8,
    optimize: std.builtin.OptimizeMode,
) void {
    for (registry.entries.items) |entry| {
        // The same function that writes these paths into manifest.json, so the two can't drift.
        const artifact_path = asset.Manifest.artifactPath(b.allocator, entry.kind(), entry.source_path) catch @panic("OOM");
        const source = b.path(b.pathJoin(&.{ source_root, entry.source_path }));

        switch (entry.metadata) {
            .shader => |shader_metadata| {
                const spirv = shaders.compileShader(
                    b,
                    tools.shader_compiler,
                    optimize,
                    source,
                    shader_metadata.stage,
                    std.fs.path.basename(artifact_path),
                );
                _ = merged.addCopyFile(spirv, artifact_path);
            },
            // No processing yet, so the artifact is the source. When there is, it becomes another
            // tool invocation here.
            .texture => _ = merged.addCopyFile(source, artifact_path),
            // The one entry that installs *two* artifacts: its layout, and the page image the
            // layout names. Still one `addCopyFile` each, still cached per-artifact.
            .atlas => {
                _ = merged.addCopyFile(source, artifact_path);

                const layout = readAtlasLayout(b, source_root, entry.source_path);
                const page = atlasPagePaths(b, entry, artifact_path, layout.meta.image);
                _ = merged.addCopyFile(b.path(b.pathJoin(&.{ source_root, page.source })), page.artifact);
            },
        }
    }
}

/// Renders `manifest.json`'s bytes. No subprocess and no build step: the content is fully
/// determined by `registry.json` plus the artifact-path scheme, both of which are available right
/// here at configure time.
///
/// The same bytes for every install kind — the manifest holds only what the runtime reads, so
/// there is nothing in it for a dist build to strip.
fn renderManifest(b: *std.Build, registry: asset.Registry) []const u8 {
    const manifest = asset.Manifest.fromRegistry(b.allocator, registry) catch @panic("OOM");

    var out: std.Io.Writer.Allocating = .init(b.allocator);
    manifest.write(&out.writer) catch @panic("OOM");
    out.writer.writeByte('\n') catch @panic("OOM");
    return out.written();
}

/// A generated Zig file naming every asset in the registry, for the app to `@import`:
///
///     pub const test_texture: asset.TextureHandle = .fromInt(0x59872d1c…);
///
/// Referencing an asset by name means renaming or deleting it breaks the build, rather than
/// failing with `AssetNotFound` at run time. Handles are kind-typed rather than the `Handle`
/// union, so they pass straight into `Assets.texture`/`shaderCode` and using a shader name where a
/// texture is wanted is a compile error.
///
/// Build-time convenience only — nothing at runtime consumes this, which is why it lives here and
/// not in `src/assets/` beside the registry and manifest formats.
///
/// Returned as a `LazyPath` rather than a module so the caller decides where it lands:
/// ```zig
/// app_module.addAnonymousImport("asset_names", .{
///     .root_source_file = assets.assetNames(b, registry_path),
///     .imports = &.{.{ .name = "asset", .module = asset_module }},
/// });
/// ```
/// The generated file does `@import("asset")`, so that import must be supplied — it is not
/// inherited from the importing module.
pub fn assetNames(b: *std.Build, registry_path: []const u8, source_root: []const u8) std.Build.LazyPath {
    const registry = readRegistry(b, registry_path);

    var out: std.Io.Writer.Allocating = .init(b.allocator);
    renderAssetNames(b, &out.writer, registry, source_root) catch @panic("OOM");

    return b.addWriteFiles().add("asset_names.zig", out.written());
}

fn renderAssetNames(b: *std.Build, writer: *std.Io.Writer, registry: asset.Registry, source_root: []const u8) !void {
    try writer.writeAll(
        \\//! Generated from registry.json — do not edit.
        \\
        \\const asset = @import("asset");
        \\
        \\
    );

    for (registry.entries.items) |entry| {
        const type_name = switch (entry.kind()) {
            .texture => "TextureHandle",
            .shader => "ShaderHandle",
            .atlas => "AtlasHandle",
        };
        try writer.writeAll("pub const ");
        try writeIdentifier(writer, entry.name);
        // `fromInt` asserts the v4 bits, and these are comptime-evaluated container-level consts,
        // so a malformed uuid in the registry becomes a compile error rather than a bad handle.
        try writer.print(": asset.{s} = .fromInt(0x{x:0>32});\n", .{ type_name, entry.uuid.value });

        if (entry.kind() == .atlas) try renderAtlasSprites(b, writer, entry, source_root);
    }
}

/// A namespace of sprite indices per atlas, so an app names a sprite the way it names an asset and
/// renaming one in the layout breaks the build rather than silently drawing the wrong thing.
///
/// Indices rather than names: the value goes straight into `Atlas.sprite`, so the per-quad cost is
/// an array index instead of a string compare.
fn renderAtlasSprites(b: *std.Build, writer: *std.Io.Writer, entry: asset.Registry.Entry, source_root: []const u8) !void {
    const layout = readAtlasLayout(b, source_root, entry.source_path);

    try writer.print("/// Sprite indices for `{s}`, in the order its layout lists them.\n", .{entry.name});
    try writer.writeAll("pub const ");
    try writeIdentifier(writer, b.fmt("{s}_sprites", .{entry.name}));
    try writer.writeAll(" = struct {\n");
    for (layout.frames, 0..) |frame, index| {
        try writer.writeAll("    pub const ");
        // Exporters commonly write a filename with an extension here ("player 0.png"), which is not
        // a bare identifier — `writeIdentifier` quotes it rather than mangling it.
        try writeIdentifier(writer, frame.filename);
        try writer.print(": u32 = {d};\n", .{index});
    }
    try writer.writeAll("};\n");
}

/// Asset names are free-form in the registry, so anything that isn't already a legal bare
/// identifier is emitted as a quoted one. `@"my asset"` is still referenced as `names.@"my asset"`.
fn writeIdentifier(writer: *std.Io.Writer, name: []const u8) !void {
    if (std.zig.isValidId(name)) {
        try writer.writeAll(name);
        return;
    }
    try writer.writeAll("@\"");
    try std.zig.stringEscape(name, writer);
    try writer.writeAll("\"");
}

/// A single installable directory holding every artifact (`shaders/<name>.spv`,
/// `textures/<name>`) plus `manifest.json`, for `install.zig`'s `addInstallDirectory`-based
/// packaging.
///
/// The same directory for every install kind. Whether the asset *sources* are installed beside it
/// is `installAssets`' decision, not this one — `manifest.json` holds only what the runtime reads,
/// so there is nothing here for a dist build to strip.
pub fn createArtifacts(
    b: *std.Build,
    registry_path: []const u8,
    source_root: []const u8,
    tools: Tools,
    optimize: std.builtin.OptimizeMode,
) std.Build.LazyPath {
    const registry = readRegistry(b, registry_path);

    const merged = b.addWriteFiles();
    addArtifacts(b, merged, tools, registry, source_root, optimize);
    _ = merged.add("manifest.json", renderManifest(b, registry));

    return merged.getDirectory();
}
