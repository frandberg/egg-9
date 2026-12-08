//! What a backend reads from a shader's SPIR-V itself: a compute or mesh shader's group size, which
//! Metal's dispatch and mesh draw take and the converted MSL does not carry.

const std = @import("std");

const magic = 0x07230203;
const op_execution_mode = 16;
const execution_mode_local_size = 17;

/// The group size `spirv` declares (`layout(local_size_x = …) in;`), `null` when it declares none or is no
/// SPIR-V: its five-word header first.
pub fn findLocalSize(spirv: []const u32) ?[3]u32 {
    if (spirv.len < 5 or spirv[0] != magic) return null;
    var at: usize = 5;
    while (at < spirv.len) {
        const words: usize = spirv[at] >> 16;
        if (words == 0 or at + words > spirv.len) return null;
        if (spirv[at] & 0xffff == op_execution_mode and words == 6 and spirv[at + 2] == execution_mode_local_size) {
            return spirv[at + 3 ..][0..3].*;
        }
        at += words;
    }
    return null;
}

/// A SPIR-V header and, when `local_size` is given, the one instruction declaring it.
pub fn makeTestModule(comptime local_size: ?[3]u32) [if (local_size == null) 5 else 11]u32 {
    const header = [5]u32{ magic, 0x00010600, 0, 2, 0 };
    return if (local_size) |size| header ++ [6]u32{ 6 << 16 | op_execution_mode, 1, execution_mode_local_size, size[0], size[1], size[2] } else header;
}

test "a compute shader's group size is read from its execution mode, and none from a module without one or no module" {
    // Another instruction first, which the walk steps over: OpCapability Shader.
    const module = [_]u32{ magic, 0x00010600, 0, 2, 0, 2 << 16 | 17, 1 } ++ makeTestModule(.{ 64, 2, 1 })[5..].*;
    try std.testing.expectEqual([3]u32{ 64, 2, 1 }, findLocalSize(&module).?);
    try std.testing.expectEqual(null, findLocalSize(&makeTestModule(null)));
    try std.testing.expectEqual(null, findLocalSize(&.{ 1, 2, 3, 4, 5, 6 }));
    // An instruction claiming more words than the module holds.
    const cut = [_]u32{ magic, 0x00010600, 0, 2, 0, 9 << 16 | 16, 1 };
    try std.testing.expectEqual(null, findLocalSize(&cut));
}
