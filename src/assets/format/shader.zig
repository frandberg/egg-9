/// What `registry.json` stores for a shader: its stage and entry point. Plain data — field names are
/// the JSON keys. The target environment and the optimize mode are not here: the build decides them
/// (`build/internal/shaders.zig:compileShader`).
pub const MetaData = struct {
    stage: Stage,
    entry_point: [:0]const u8 = "main",
};

/// The stages the engine uses. The compiler supports all fourteen of glslang's, so another is a member
/// here and an arm in `build/internal/shaders.zig:stageArg`.
pub const Stage = enum {
    vertex,
    fragment,
};
