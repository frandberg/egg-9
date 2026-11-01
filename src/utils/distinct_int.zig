const std = @import("std");

/// A handle type: an integer made distinct by `tag`, so two kinds of handle cannot be passed for one
/// another. `next` mints a value never minted before in this process.
pub fn DistinctInt(comptime tag: @EnumLiteral(), IntT: type) type {
    if (@typeInfo(IntT) != .int) {
        @compileError("IntT must be an integer type");
    }
    return struct {
        value: IntT,

        /// Why a value means nothing outside this process — it is minted fresh by it — as a sentence:
        /// the reason a serializer that refuses live-only types gives, by reading this declaration.
        pub const live_only = "a " ++ @tagName(tag) ++ " handle minted by this process, meaningless in a file; " ++
            "authored data names an asset by its asset handle";

        /// Per handle type, for the process: the one piece of global state minting needs. It is
        /// identity, not state anyone reads — a value is never reused, so a stale handle misses rather
        /// than aliasing something live — and it is atomic, because handles are minted by whoever
        /// implements an interface, on whatever thread calls it.
        var next_value: std.atomic.Value(IntT) = .init(0);

        pub fn next() @This() {
            return .{ .value = next_value.fetchAdd(1, .monotonic) };
        }

        pub fn eql(lhs: @This(), rhs: @This()) bool {
            return lhs.value == rhs.value;
        }

        pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
            try writer.print("{s}: {}", .{ @tagName(tag), self.value });
        }
    };
}
