const std = @import("std");

const format = @import("../../src/assets/format/format.zig");

/// The Vulkan environment every shader in this engine targets.
const target = "Vulkan-1.3";

/// Compiles one GLSL source to SPIR-V and returns the result.
///
/// The single entry point for shader compilation in the whole build: the engine's own shaders
/// (`Internal`) and registry assets both come through here, so they cannot drift apart on flags
/// (`build/CLAUDE.md`).
///
/// `stage` is passed explicitly — from the asset's metadata — not inferred by `mr_glsl` from the
/// file's extension, so a shader's stage is not a property of its filename and a `.glsl` file works.
pub fn compileShader(
    b: *std.Build,
    /// The shader compiler's executable.
    compiler: std.Build.LazyPath,
    optimize: std.builtin.OptimizeMode,
    source_path: std.Build.LazyPath,
    stage: format.shader.Stage,
    output_name: []const u8,
    /// Directories `#include "…"` searches (with `GL_ARB_shading_language_include`). Passed in, not
    /// derived from `b`: the asset pipeline calls this with a *consumer's* builder, where
    /// `b.path("src/…")` would name the consumer's tree.
    include_dirs: []const std.Build.LazyPath,
) std.Build.LazyPath {
    const compile_shader = std.Build.Step.Run.create(b, b.fmt("run mr_glsl ({s})", .{output_name}));
    compile_shader.addFileArg(compiler);
    compile_shader.addArgs(&.{ "--target", target, "--stage", stageArg(stage) });
    // A mesh shader at SPIR-V 1.5: at 1.6 glslang declares its group size by `LocalSizeId`, which the
    // converter reads as none, and the MSL's loops over its outputs then never end (`build/CLAUDE.md`).
    if (stage == .mesh) compile_shader.addArgs(&.{ "--spirv-version", "1.5" });
    for (include_dirs) |dir| {
        compile_shader.addArg("--include-path");
        compile_shader.addDirectoryArg(dir);
    }
    // A directory argument hashes its path, not its contents (`build/CLAUDE.md`), so without the
    // dependency file an edit to an included file would not recompile the shaders that include it.
    if (include_dirs.len > 0) {
        compile_shader.addArg("--write-deps");
        _ = compile_shader.addDepFileOutputArg("deps.d");
    }

    switch (optimize) {
        .debug => compile_shader.addArg("--debug"),
        .safe, .fast => compile_shader.addArg("--optimize-perf"),
        .small => compile_shader.addArgs(&.{ "--optimize-perf", "--optimize-size" }),
    }

    compile_shader.addFileArg(source_path);
    return compile_shader.addOutputFileArg(output_name);
}

/// The Metal Shading Language version every converted shader targets: MSL 3, which the Metal backend's
/// argument buffers of resource ids and GPU addresses need.
const msl_version = "30000";

/// Converts one shader's SPIR-V to the Metal Shading Language and returns the result, its entry point
/// `format.shader.msl_entry_point`.
///
/// The single place the conversion's options are decided, for the engine's shaders and registry
/// assets alike: each global table (`src/core/gpu/bindless.glsl`) an argument buffer of its own in device
/// memory, sets 0 and 1 at buffers 0 and 1 and the push constants after them; y flipped at the end of a
/// vertex shader, since Metal's clip space is y up where the interface's target pixels are y down
/// (`src/core/CLAUDE.md`).
pub fn convertShader(
    b: *std.Build,
    /// The shader converter's executable.
    converter: std.Build.LazyPath,
    spirv: std.Build.LazyPath,
    stage: format.shader.Stage,
    /// The SPIR-V's entry point, renamed in the MSL.
    entry_point: []const u8,
    output_name: []const u8,
) std.Build.LazyPath {
    const convert = std.Build.Step.Run.create(b, b.fmt("run spirv_cross ({s})", .{output_name}));
    convert.addFileArg(converter);
    convert.addFileArg(spirv);
    convert.addArgs(&.{ "--msl", "--msl-version", msl_version });
    // Each global table an argument buffer of its own, in device memory since its length is unknown.
    convert.addArgs(&.{ "--msl-argument-buffers", "--msl-argument-buffer-tier", "2" });
    convert.addArgs(&.{ "--msl-device-argument-buffer", "0", "--msl-device-argument-buffer", "1" });
    convert.addArg("--flip-vert-y");
    convert.addArgs(&.{ "--rename-entry-point", entry_point, format.shader.msl_entry_point, stageArg(stage) });
    convert.addArg("--output");
    return convert.addOutputFileArg(output_name);
}

/// One of the engine's own shaders: the renderer's and `imgui_integration`'s, which their modules
/// `@embedFile`. They are compiled once and committed beside their sources, in each form a backend reads
/// (`Form`) and a variant per mode (`Variant`), so a build embeds them without running a shader compiler;
/// `zig build engine-shaders` rewrites them and `zig build test` checks them against their sources
/// (`build/CLAUDE.md`).
pub const Internal = struct {
    /// The GLSL source, relative to egg-9's root.
    source: []const u8,
    stage: format.shader.Stage,
    /// The module that embeds it, which decides the directories its `#include`s search.
    module: Module,
    /// What its module embeds it as: `<name>_spirv` and `<name>_msl`, one anonymous import per form.
    name: []const u8,

    pub const Module = enum { engine, imgui };

    /// Where its `form` as `variant` is committed, relative to egg-9's root: `spirv/<variant>/` or
    /// `msl/<variant>/` beside its source.
    pub fn committedPath(shader: Internal, b: *std.Build, form: Form, variant: Variant) []const u8 {
        const dir = std.fs.path.dirname(shader.source).?;
        return b.fmt("{s}/{t}/{t}/{s}{s}", .{ dir, form, variant, std.fs.path.basename(shader.source), form.extension() });
    }

    /// Its `form` as `variant`, made from its source by the build's tools. `b` is egg-9's own builder,
    /// whose root its paths are relative to.
    pub fn make(shader: Internal, b: *std.Build, tools: InternalTools, form: Form, variant: Variant) std.Build.LazyPath {
        const spirv = shader.compile(b, tools.compiler, variant);
        return switch (form) {
            .spirv => spirv,
            .msl => convertShader(b, tools.converter, spirv, shader.stage, "main", b.fmt("{s}.{t}.metal", .{ shader.name, variant })),
        };
    }

    fn compile(shader: Internal, b: *std.Build, compiler: std.Build.LazyPath, variant: Variant) std.Build.LazyPath {
        // `bindless.glsl`, the global tables' declaration, lives beside the interface it describes; what
        // every renderer's shaders include (`color.glsl`) beside the parts they share, and what one
        // renderer's include (`quad.glsl`, …) beside its shaders. The directories are one namespace, so
        // an include's name is unique across them (`build/CLAUDE.md`).
        const include_dirs: []const std.Build.LazyPath = switch (shader.module) {
            .engine => &.{ b.path("src/core/gpu"), b.path("src/engine/render_parts/shaders"), b.path("src/engine/renderer2d/shaders"), b.path("src/engine/renderer3d/shaders") },
            .imgui => &.{b.path("src/core/gpu")},
        };
        // Named by its embed name and variant, unique across the engine's shaders: a test module
        // embedding two generated files of one name reads one for both under `--fuzz` (`build/CLAUDE.md`).
        const output_name = b.fmt("{s}.{t}.spv", .{ shader.name, variant });
        return compileShader(b, compiler, variant.mode(), b.path(shader.source), shader.stage, output_name, include_dirs);
    }
};

/// The tools that make an internal shader's forms: the compiler and the converter.
pub const InternalTools = struct {
    compiler: std.Build.LazyPath,
    converter: std.Build.LazyPath,
};

/// What a backend reads a shader as: SPIR-V (Vulkan's) or the Metal Shading Language (Metal's), made
/// from it.
pub const Form = enum {
    spirv,
    msl,

    fn extension(form: Form) []const u8 {
        return switch (form) {
            .spirv => ".spv",
            .msl => ".metal",
        };
    }
};

/// Which compiled form of the engine's shaders a build embeds: `debug` — unoptimized, with the debug
/// information a shader debugger reads — in a debug build, `release` in any other.
pub const Variant = enum {
    debug,
    release,

    pub fn of(optimize: std.builtin.OptimizeMode) Variant {
        return if (optimize == .debug) .debug else .release;
    }

    /// The mode the variant is compiled in.
    fn mode(variant: Variant) std.builtin.OptimizeMode {
        return switch (variant) {
            .debug => .debug,
            .release => .fast,
        };
    }
};

/// Every shader of the engine's own (`Internal`).
pub const internal = [_]Internal{
    .{ .source = "src/engine/renderer2d/shaders/batch.vert", .stage = .vertex, .module = .engine, .name = "batch_vert" },
    .{ .source = "src/engine/renderer2d/shaders/batch_triangle.vert", .stage = .vertex, .module = .engine, .name = "batch_triangle_vert" },
    .{ .source = "src/engine/renderer2d/shaders/batch.frag", .stage = .fragment, .module = .engine, .name = "batch_frag" },
    .{ .source = "src/engine/renderer2d/shaders/batch_lit.frag", .stage = .fragment, .module = .engine, .name = "batch_lit_frag" },
    .{ .source = "src/engine/renderer2d/shaders/batch_ranked.frag", .stage = .fragment, .module = .engine, .name = "batch_ranked_frag" },
    .{ .source = "src/engine/renderer2d/shaders/silhouette.vert", .stage = .vertex, .module = .engine, .name = "silhouette_vert" },
    .{ .source = "src/engine/renderer2d/shaders/silhouette.frag", .stage = .fragment, .module = .engine, .name = "silhouette_frag" },
    .{ .source = "src/engine/render_parts/shaders/fullscreen.vert", .stage = .vertex, .module = .engine, .name = "fullscreen_vert" },
    .{ .source = "src/engine/renderer2d/shaders/post.frag", .stage = .fragment, .module = .engine, .name = "post_2d_frag" },
    .{ .source = "src/engine/renderer2d/shaders/light.vert", .stage = .vertex, .module = .engine, .name = "light_vert" },
    .{ .source = "src/engine/renderer2d/shaders/light.frag", .stage = .fragment, .module = .engine, .name = "light_frag" },
    .{ .source = "src/engine/renderer2d/shaders/bloom_down_lit.frag", .stage = .fragment, .module = .engine, .name = "bloom_down_lit_frag" },
    .{ .source = "src/engine/render_parts/shaders/bloom_down.frag", .stage = .fragment, .module = .engine, .name = "bloom_down_frag" },
    .{ .source = "src/engine/render_parts/shaders/bloom_up.frag", .stage = .fragment, .module = .engine, .name = "bloom_up_frag" },
    .{ .source = "src/engine/renderer2d/shaders/background.frag", .stage = .fragment, .module = .engine, .name = "background_frag" },
    .{ .source = "src/engine/renderer3d/shaders/mesh.vert", .stage = .vertex, .module = .engine, .name = "mesh_vert" },
    .{ .source = "src/engine/renderer3d/shaders/mesh.frag", .stage = .fragment, .module = .engine, .name = "mesh_frag" },
    .{ .source = "src/engine/renderer3d/shaders/mesh_mask.frag", .stage = .fragment, .module = .engine, .name = "mesh_mask_frag" },
    .{ .source = "src/engine/renderer3d/shaders/shadow.vert", .stage = .vertex, .module = .engine, .name = "shadow_vert" },
    .{ .source = "src/engine/renderer3d/shaders/shadow_mask.frag", .stage = .fragment, .module = .engine, .name = "shadow_mask_frag" },
    .{ .source = "src/engine/renderer3d/shaders/cluster.mesh", .stage = .mesh, .module = .engine, .name = "cluster_mesh" },
    .{ .source = "src/engine/renderer3d/shaders/cluster.frag", .stage = .fragment, .module = .engine, .name = "cluster_frag" },
    .{ .source = "src/engine/renderer3d/shaders/cluster_mask.frag", .stage = .fragment, .module = .engine, .name = "cluster_mask_frag" },
    .{ .source = "src/engine/renderer3d/shaders/cluster_shadow.mesh", .stage = .mesh, .module = .engine, .name = "cluster_shadow_mesh" },
    .{ .source = "src/engine/renderer3d/shaders/cluster_cull.comp", .stage = .compute, .module = .engine, .name = "cluster_cull_comp" },
    .{ .source = "src/engine/renderer3d/shaders/post.frag", .stage = .fragment, .module = .engine, .name = "post_3d_frag" },
    .{ .source = "src/engine/renderer3d/shaders/lines.vert", .stage = .vertex, .module = .engine, .name = "lines_vert" },
    .{ .source = "src/engine/renderer3d/shaders/lines.frag", .stage = .fragment, .module = .engine, .name = "lines_frag" },
    .{ .source = "src/imgui/gui/shaders/imgui.vert", .stage = .vertex, .module = .imgui, .name = "imgui_vert" },
    .{ .source = "src/imgui/gui/shaders/imgui.frag", .stage = .fragment, .module = .imgui, .name = "imgui_frag" },
};

/// Attaches to `module` the committed `optimize` variant of each of the engine's shaders that `owner`
/// embeds, in every form. `b` is egg-9's own builder.
pub fn embedInternal(b: *std.Build, module: *std.Build.Module, owner: Internal.Module, optimize: std.builtin.OptimizeMode) void {
    for (internal) |shader| {
        if (shader.module != owner) continue;
        for (std.enums.values(Form)) |form| {
            module.addAnonymousImport(b.fmt("{s}_{t}", .{ shader.name, form }), .{ .root_source_file = b.path(shader.committedPath(b, form, .of(optimize))) });
        }
    }
}

/// What `zig build engine-shaders` runs: each of the engine's shaders made in each form as each
/// variant, copied over its committed file.
pub fn addInternalUpdate(b: *std.Build, tools: InternalTools) *std.Build.Step {
    const update = b.addUpdateSourceFiles();
    for (internal) |shader| {
        for (std.enums.values(Form)) |form| for (std.enums.values(Variant)) |variant| {
            update.addCopyFileToSource(shader.make(b, tools, form, variant), shader.committedPath(b, form, variant));
        };
    }
    return &update.step;
}

/// `format.shader.Stage` spells stages out; the compiler uses glslang's abbreviations.
fn stageArg(stage: format.shader.Stage) []const u8 {
    return switch (stage) {
        .vertex => "vert",
        .fragment => "frag",
        .compute => "comp",
        .mesh => "mesh",
    };
}
