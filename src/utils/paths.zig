//! Where an application keeps what a user leaves behind.

const std = @import("std");

/// The per-user directory an application keeps its settings in — key bindings, a window layout — by each
/// platform's own convention:
///
/// - macOS: `$HOME/Library/Application Support/<app>`
/// - Windows: `%APPDATA%\<app>`
/// - elsewhere: `$XDG_CONFIG_HOME/<app>`, or `$HOME/.config/<app>` when that is unset or relative —
///   the XDG spec says a relative value is invalid and to be ignored
///
/// Pure: the OS and the environment are arguments, so every rule is tested on any host. Zig 0.17's
/// std has no helper for this (`getAppDataDir` is gone), and beside the executable is the wrong
/// place: a signed macOS bundle must not write into itself, and an install directory is a build
/// product, not somewhere a user preference survives. The directory is not created. Caller owns the
/// path.
pub fn userConfigDir(
    allocator: std.mem.Allocator,
    os: std.Target.Os.Tag,
    environ: *const std.process.Environ.Map,
    app: []const u8,
) ![]u8 {
    switch (os) {
        .macos => {
            const home = environ.get("HOME") orelse return error.HomeNotFound;
            return std.mem.join(allocator, "/", &.{ home, "Library", "Application Support", app });
        },
        .windows => {
            const app_data = environ.get("APPDATA") orelse return error.AppDataNotFound;
            return std.mem.join(allocator, "\\", &.{ app_data, app });
        },
        else => {
            if (environ.get("XDG_CONFIG_HOME")) |config| {
                if (std.fs.path.isAbsolutePosix(config)) return std.mem.join(allocator, "/", &.{ config, app });
            }
            const home = environ.get("HOME") orelse return error.HomeNotFound;
            return std.mem.join(allocator, "/", &.{ home, ".config", app });
        },
    }
}

fn expectDir(expected: []const u8, os: std.Target.Os.Tag, pairs: []const [2][]const u8) !void {
    var environ = std.process.Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    for (pairs) |pair| try environ.put(pair[0], pair[1]);
    const dir = try userConfigDir(std.testing.allocator, os, &environ, "egg-9");
    defer std.testing.allocator.free(dir);
    try std.testing.expectEqualStrings(expected, dir);
}

test "each platform keeps settings where its users look for them" {
    try expectDir("/Users/me/Library/Application Support/egg-9", .macos, &.{.{ "HOME", "/Users/me" }});
    try expectDir("C:\\Users\\me\\AppData\\Roaming\\egg-9", .windows, &.{.{ "APPDATA", "C:\\Users\\me\\AppData\\Roaming" }});
    try expectDir("/home/me/.config/egg-9", .linux, &.{.{ "HOME", "/home/me" }});
}

test "XDG_CONFIG_HOME wins over HOME, unless it is relative" {
    try expectDir("/xdg/egg-9", .linux, &.{ .{ "HOME", "/home/me" }, .{ "XDG_CONFIG_HOME", "/xdg" } });
    try expectDir("/home/me/.config/egg-9", .linux, &.{ .{ "HOME", "/home/me" }, .{ "XDG_CONFIG_HOME", "relative/path" } });
}

test "with nowhere to put it, the platform's variable is named in the error" {
    var environ = std.process.Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    try std.testing.expectError(error.HomeNotFound, userConfigDir(std.testing.allocator, .macos, &environ, "egg-9"));
    try std.testing.expectError(error.AppDataNotFound, userConfigDir(std.testing.allocator, .windows, &environ, "egg-9"));
}
