//! The engine's committed shaders (`build/internal/shaders.zig`, `Internal`) against their sources:
//! each form and variant made here by the build, beside the file a build embeds. A shader edited
//! without `zig build engine-shaders` would otherwise ship its old SPIR-V or MSL with nothing noticing.

const std = @import("std");
const paths = @import("shaders").paths;

test "each committed shader is what its source compiles to" {
    // Each name is formatted at compile time, which costs branches by the shader.
    @setEvalBranchQuota(1000 * paths.len + 1000);
    var stale: usize = 0;
    inline for (paths, 0..) |path, index| {
        const compiled = @embedFile(std.fmt.comptimePrint("compiled_{d}", .{index}));
        const committed = @embedFile(std.fmt.comptimePrint("committed_{d}", .{index}));
        if (!std.mem.eql(u8, compiled, committed)) {
            std.debug.print("{s} is not what its source compiles to: run `zig build engine-shaders`\n", .{path});
            stale += 1;
        }
    }
    try std.testing.expectEqual(0, stale);
}
