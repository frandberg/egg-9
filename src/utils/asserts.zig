const std = @import("std");
const builtin = @import("builtin");

pub fn assert(condition: bool, comptime fmt: []const u8, args: anytype) void {
    if (builtin.mode == .Debug or builtin.mode == .ReleaseSafe) {
        if (!condition) {
            std.debug.panic(fmt, args);
        }
    }
}
