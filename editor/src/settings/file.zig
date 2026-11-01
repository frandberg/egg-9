//! A settings file: where it is kept, and read and written whole. What the editor remembers is never
//! worth stopping for, so a file that cannot be read or written is a warning, and the editor goes on
//! without it.
//!
//! **One settings directory, named for the editor** (`editor_options.name`), whatever project is open:
//! its settings, the projects opened last and ImGui's layout.

const std = @import("std");
const application = @import("application");
const options = @import("editor_options");
const Application = @import("../Application.zig");
const utils = @import("utils");

const log = std.log.scoped(.editor);

/// `file_name` in the editor's settings directory, made if it is missing. `null`, with a warning, when
/// there is no such directory: the editor then remembers nothing between runs rather than writing
/// somewhere arbitrary, like its working directory. Caller owns the path.
pub fn findPath(ctx: application.Context(Application.declaration), file_name: []const u8) std.mem.Allocator.Error!?[:0]u8 {
    const dir = ctx.userConfigDir(ctx.allocator, options.name) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            log.warn("no settings directory ({t}); nothing will be remembered between runs", .{err});
            return null;
        },
    };
    defer ctx.allocator.free(dir);
    std.Io.Dir.cwd().createDirPath(ctx.io, dir) catch |err| {
        log.warn("cannot create {s} ({t}); nothing will be remembered between runs", .{ dir, err });
        return null;
    };
    return try std.fs.path.joinZ(ctx.allocator, &.{ dir, file_name });
}

/// The bytes at `path`, owned, or `null` when there are none to read: no file yet, silently, or one
/// that cannot be read, with a warning. Out of memory is `error.OutOfMemory`: read as no file, the
/// next write would replace what is remembered.
pub fn read(allocator: std.mem.Allocator, io: std.Io, path: []const u8) std.mem.Allocator.Error!?[]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(1 << 16)) catch |err| switch (err) {
        error.FileNotFound => null,
        error.OutOfMemory => |e| e,
        else => {
            log.warn("cannot read {s} ({t}); starting afresh", .{ path, err });
            return null;
        },
    };
}

/// `value` as JSON at `path`, all or nothing (`utils.file.writeAtomically`); a failure is a warning.
pub fn write(allocator: std.mem.Allocator, io: std.Io, path: []const u8, value: anytype) void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    std.json.Stringify.value(value, .{ .whitespace = .indent_2 }, &out.writer) catch return;
    utils.file.writeAtomically(io, path, out.written()) catch |err| log.warn("cannot write {s} ({t})", .{ path, err });
}
