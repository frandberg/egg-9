const std = @import("std");

const asset = @import("../../src/assets/root.zig");

/// The Vulkan environment every shader in this engine targets.
const target = "Vulkan-1.3";

/// Compiles one GLSL source to SPIR-V and returns the result.
///
/// The single entry point for shader compilation in the whole build: engine-internal shaders (the
/// ones `@embedFile`d into `BatchRenderer`) and registry assets both come through here, so they
/// cannot drift apart on flags. They used to — internal shaders were built `--target Vulkan-1.3`
/// while asset shaders went through a different compiler entirely and silently got its Vulkan 1.0
/// default.
///
/// `stage` is passed explicitly rather than left to the compiler's extension inference, because an
/// artifact's output name need not carry the source's extension.
pub fn compileShader(
    b: *std.Build,
    compiler: *std.Build.Step.Compile,
    optimize: std.builtin.OptimizeMode,
    source_path: std.Build.LazyPath,
    stage: asset.shader.Stage,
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

/// `asset.shader.Stage` spells stages out; the compiler uses glslang's abbreviations.
fn stageArg(stage: asset.shader.Stage) []const u8 {
    return switch (stage) {
        .vertex => "vert",
        .fragment => "frag",
    };
}
