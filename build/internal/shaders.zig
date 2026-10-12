const std = @import("std");

const format = @import("../../src/assets/format/format.zig");

/// The Vulkan environment every shader in this engine targets.
const target = "Vulkan-1.3";

/// Compiles one GLSL source to SPIR-V and returns the result.
///
/// The single entry point for shader compilation in the whole build: engine-internal shaders (the
/// ones `@embedFile`d into `BatchRenderer` and `FullscreenPass`), `imgui_integration`'s, and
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
) std.Build.LazyPath {
    const compile_shader = b.addRunArtifact(compiler);
    compile_shader.addArgs(&.{ "--target", target, "--stage", stageArg(stage) });

    switch (optimize) {
        .Debug => compile_shader.addArg("--debug"),
        .ReleaseSafe, .ReleaseFast => compile_shader.addArg("--optimize-perf"),
        .ReleaseSmall => compile_shader.addArgs(&.{ "--optimize-perf", "--optimize-size" }),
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
