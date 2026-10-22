//! A settings file read and written whole: what the editor remembers is never worth stopping for, so a
//! file that cannot be read or written is a warning, and the editor goes on without it.

const std = @import("std");
const Document = @import("../document/Document.zig");

const log = std.log.scoped(.editor);

/// The bytes at `path`, owned, or `null` when there are none to read: no file yet, silently, or one
/// that cannot be read, with a warning.
pub fn read(allocator: std.mem.Allocator, io: std.Io, path: []const u8) ?[]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(1 << 16)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => {
            log.warn("cannot read {s} ({t}); starting afresh", .{ path, err });
            return null;
        },
    };
}

/// `value` as JSON at `path`, all or nothing (`Document.writeAtomically`); a failure is a warning.
pub fn write(allocator: std.mem.Allocator, io: std.Io, path: []const u8, value: anytype) void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    std.json.Stringify.value(value, .{ .whitespace = .indent_2 }, &out.writer) catch return;
    Document.writeAtomically(io, path, out.written()) catch |err| log.warn("cannot write {s} ({t})", .{ path, err });
}
