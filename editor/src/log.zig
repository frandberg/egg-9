//! The program's log, kept for the Log panel as well as written to stderr.
//!
//! `root.zig` installs `logFn` as the editor's `std_options.logFn`, which the runtime forwards
//! (`src/runtime/CLAUDE.md`). Global because a `logFn` has no context argument — the one global in
//! the editor, and the reason it exists.

const std = @import("std");
const LogBuffer = @import("LogBuffer.zig").LogBuffer;

pub const Buffer = LogBuffer(512);

pub var buffer: Buffer = .{};

pub fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    std.log.defaultLog(level, scope, format, args);
    var bytes: [Buffer.line_bytes]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&bytes);
    const prefix = if (scope == .default) "" else @tagName(scope) ++ ": ";
    // A line longer than the buffer keeps what fitted.
    writer.print(prefix ++ format, args) catch {};
    buffer.append(std.Options.debug_io, level, writer.buffered());
}
