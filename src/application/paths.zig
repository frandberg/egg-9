//! Where an application keeps what a user leaves behind.

const std = @import("std");

/// The per-user directory an application keeps its settings in — key bindings, a window layout — by
/// macOS's convention: `$HOME/Library/Application Support/<app>`.
///
/// Pure: the environment is an argument. The directory is not created. Caller owns the path.
/// `error.HomeNotFound` when `HOME` is unset.
pub const UserConfigDirError = std.mem.Allocator.Error || error{HomeNotFound};

pub fn userConfigDir(allocator: std.mem.Allocator, environ: *const std.process.Environ.Map, app: []const u8) UserConfigDirError![]u8 {
    const home = environ.get("HOME") orelse return error.HomeNotFound;
    return std.mem.join(allocator, "/", &.{ home, "Library", "Application Support", app });
}

test "settings are kept in Application Support, and with no home the variable is named in the error" {
    var environ = std.process.Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    try std.testing.expectError(error.HomeNotFound, userConfigDir(std.testing.allocator, &environ, "egg-9"));
    try environ.put("HOME", "/Users/me");
    const dir = try userConfigDir(std.testing.allocator, &environ, "egg-9");
    defer std.testing.allocator.free(dir);
    try std.testing.expectEqualStrings("/Users/me/Library/Application Support/egg-9", dir);
}
