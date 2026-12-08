/// What `registry.json` stores for a shader: its stage and entry point. Plain data — field names are
/// the JSON keys. The target environment and the optimize mode are not here: the build decides them
/// (`build/internal/shaders.zig:compileShader`).
pub const MetaData = struct {
    stage: Stage,
    entry_point: [:0]const u8 = "main",
};

/// The entry point of every shader's Metal Shading Language, whatever its SPIR-V's (`entry_point`) is:
/// the converter renames it (`build/internal/shaders.zig:convertShader`), since MSL reserves `main`.
pub const msl_entry_point = "main0";

/// The stages the engine uses. The compiler supports all fourteen of glslang's, so another is a member
/// here and an arm in `build/internal/shaders.zig:stageArg`.
pub const Stage = enum {
    vertex,
    fragment,
    compute,
    mesh,
};
