const std = @import("std");

pub fn DistinctInt(comptime tag: @EnumLiteral(), IntT: type) type {
    if (@typeInfo(IntT) != .int) {
        @compileError("IntT must be an integer type");
    }
    return struct {
        value: IntT,

        /// Minted fresh by this process, so a scene refuses to hold one, with this as the reason
        /// (`engine.scene`'s serializer reads the declaration).
        pub const live_only = "a " ++ @tagName(tag) ++ " handle minted by this process, meaningless in a file; " ++
            "authored data names an asset by its asset handle";

        /// Per handle type, for the process: the one piece of global state minting needs. It is
        /// identity, not state anyone reads — a value is never reused, so a stale handle misses rather
        /// than aliasing something live — and it is atomic, because handles are minted in `core`'s
        /// interfaces on whatever thread calls them, and an asset-loading thread is planned (root
        /// `CLAUDE.md`, priorities).
        var next_value: std.atomic.Value(IntT) = .init(0);

        pub fn next() @This() {
            return .{ .value = next_value.fetchAdd(1, .monotonic) };
        }

        pub fn eql(lhs: @This(), rhs: @This()) bool {
            return lhs.value == rhs.value;
        }

        pub fn format(self: @This(), writer: *std.Io.Writer) !void {
            try writer.print("{s}: {}", .{ @tagName(tag), self.value });
        }
    };
}
