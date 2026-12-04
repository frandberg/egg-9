//! The engine's own shaders as pipelines take them: each committed in every form a backend reads and
//! embedded under `<name>_spirv` and `<name>_msl` (`build/internal/shaders.zig`, `embedInternal`).

const std = @import("std");
const core = @import("core");

const Gpu = core.Gpu;

/// The engine's shader `name` — its source's basename with `_` for `.`, `batch_vert` — in every form.
pub fn embed(comptime name: []const u8) Gpu.Pipeline.ShaderCode {
    return .{
        .spirv = @alignCast(comptime std.mem.bytesAsSlice(u32, @embedFile(name ++ "_spirv"))),
        .msl = @embedFile(name ++ "_msl"),
    };
}
