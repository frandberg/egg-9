/// Plain data: field names are the JSON keys and `std.json` derives both directions, so adding a
/// field here adds it to `registry.json` with no serialization code to update. Compiler inputs
/// that aren't authored in the registry (the target environment, the optimize mode) stay out of
/// this struct and are decided by `build/internal/shaders.zig:compileShader` instead.
///
/// `Stage` covers only what the engine uses today; the compiler supports all 14 glslang stages, so
/// widening this is a matter of adding members here and arms to `shaders.zig:stageArg`.
pub const MetaData = struct {
    stage: Stage,
    entry_point: [:0]const u8 = "main",
};

pub const Stage = enum {
    vertex,
    fragment,
};
