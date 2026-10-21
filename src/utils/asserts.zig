const std = @import("std");
const builtin = @import("builtin");

/// Panics with the formatted message when `condition` is false, in Debug and ReleaseSafe only: in
/// ReleaseFast and ReleaseSmall it checks nothing, so it is for invariants no caller can break, never
/// for a condition that has an error to return.
pub fn assert(condition: bool, comptime fmt: []const u8, args: anytype) void {
    if (builtin.mode == .debug or builtin.mode == .safe) {
        if (!condition) {
            std.debug.panic(fmt, args);
        }
    }
}
