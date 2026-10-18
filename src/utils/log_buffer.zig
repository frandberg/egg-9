//! The last lines a program logged — what a log panel, an in-game console or a crash report shows.

const std = @import("std");

/// A ring of the newest `capacity` log lines, each cut to `line_bytes`.
///
/// **Locked, because logging is not confined to the frame's thread** — the transfer path logs from
/// wherever an upload completes — and a `logFn` has no context, so the buffer it feeds is global
/// (the editor's `log.zig`). The lock is `std.Io.Mutex` taken with `std.Options.debug_io`, the same `Io` the
/// standard `defaultLog` locks stderr with, since a `logFn` is handed none of its own.
pub fn LogBuffer(comptime capacity: usize) type {
    return struct {
        const Self = @This();

        pub const lines_kept = capacity;
        pub const line_bytes = 200;

        pub const Line = struct {
            level: std.log.Level,
            bytes: [line_bytes]u8 = undefined,
            len: u8 = 0,

            pub fn text(self: *const Line) []const u8 {
                return self.bytes[0..self.len];
            }
        };

        lines: [capacity]Line = undefined,
        /// Lines ever appended; the newest is at `(appended - 1) % capacity`.
        appended: usize = 0,
        mutex: std.Io.Mutex = .init,

        /// Keep `text`, cut to `line_bytes` at a character boundary, dropping the oldest line when full.
        pub fn append(self: *Self, io: std.Io, level: std.log.Level, text: []const u8) void {
            var len = @min(text.len, line_bytes);
            // Back off a cut that would split a UTF-8 character: the panel draws these as text.
            while (len < text.len and len > 0 and text[len] & 0xC0 == 0x80) len -= 1;
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);
            const line = &self.lines[self.appended % capacity];
            line.* = .{ .level = level, .len = @intCast(len) };
            @memcpy(line.bytes[0..len], text[0..len]);
            self.appended += 1;
        }

        /// Copy the lines, oldest first, into `out` — under the lock, so a panel draws a consistent
        /// picture while another thread logs.
        pub fn snapshot(self: *Self, io: std.Io, out: *[capacity]Line) []const Line {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);
            const count = @min(self.appended, capacity);
            const first = self.appended - count;
            for (out[0..count], first..) |*line, index| line.* = self.lines[index % capacity];
            return out[0..count];
        }

        pub fn clear(self: *Self, io: std.Io) void {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);
            self.appended = 0;
        }
    };
}

test "a full buffer keeps the newest lines, oldest first" {
    var buffer: LogBuffer(4) = .{};
    const io = std.testing.io;
    for ([_][]const u8{ "one", "two", "three", "four", "five", "six" }) |text| buffer.append(io, .info, text);

    var out: [4]LogBuffer(4).Line = undefined;
    const lines = buffer.snapshot(io, &out);
    try std.testing.expectEqual(@as(usize, 4), lines.len);
    for (lines, [_][]const u8{ "three", "four", "five", "six" }) |line, expected| try std.testing.expectEqualStrings(expected, line.text());
}

test "a long line is cut on a character boundary" {
    var buffer: LogBuffer(1) = .{};
    const io = std.testing.io;
    // 199 ASCII bytes then a two-byte "é", straddling the 200-byte cut.
    var text: [201]u8 = undefined;
    @memset(text[0..199], 'x');
    text[199..201].* = "é".*;
    buffer.append(io, .warn, &text);
    var out: [1]LogBuffer(1).Line = undefined;
    const line = buffer.snapshot(io, &out)[0];
    try std.testing.expectEqual(@as(usize, 199), line.text().len);
    try std.testing.expect(std.unicode.utf8ValidateSlice(line.text()));
}
