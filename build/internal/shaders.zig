const std = @import("std");

const format = @import("../../src/assets/format/format.zig");

/// The Vulkan environment every shader in this engine targets.
const target = "Vulkan-1.3";

/// Compiles one GLSL source to SPIR-V and returns the result.
///
/// The single entry point for shader compilation in the whole build: engine-internal shaders (the
/// ones `@embedFile`d into `BatchRenderer`, `BackgroundPass` and `FullscreenPass`), `imgui_integration`'s, and
/// registry assets all come through here, so they cannot drift apart on flags. They used to — internal shaders were built `--target Vulkan-1.3`
/// while asset shaders went through a different compiler entirely and silently got its Vulkan 1.0
/// default.
///
/// `stage` comes from the asset's metadata and is passed explicitly, even though `mr_glsl` would
/// infer it from the input file's extension when `--stage` is omitted. The inference is good — a
/// reflective map over its own `Stage` field names, erroring loudly on an unknown extension — but
/// relying on it would make a shader's stage a property of its filename, and people name shaders
/// `.glsl`. Authoring it in the registry keeps the filename free.
pub fn compileShader(
    b: *std.Build,
    compiler: *std.Build.Step.Compile,
    optimize: std.builtin.OptimizeMode,
    source_path: std.Build.LazyPath,
    stage: format.shader.Stage,
    output_name: []const u8,
    /// Directories `#include "…"` searches (with `GL_ARB_shading_language_include`). Passed in, not
    /// derived from `b`: the asset pipeline calls this with a *consumer's* builder, where
    /// `b.path("src/…")` would name the consumer's tree.
    include_dirs: []const std.Build.LazyPath,
) std.Build.LazyPath {
    const compile_shader = b.addRunArtifact(compiler);
    compile_shader.addArgs(&.{ "--target", target, "--stage", stageArg(stage) });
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

/// `format.shader.Stage` spells stages out; the compiler uses glslang's abbreviations.
fn stageArg(stage: format.shader.Stage) []const u8 {
    return switch (stage) {
        .vertex => "vert",
        .fragment => "frag",
    };
}
