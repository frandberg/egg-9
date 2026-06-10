const std = @import("std");

pub fn DistinctHandle(comptime tag: @EnumLiteral(), IntT: type) type {
    if (@typeInfo(IntT) != .int) {
        @compileError("IntT must be an integer type");
    }
    return struct {
        value: IntT,

        var next_value: IntT = 0;

        pub fn next() @This() {
            const current_value = next_value;
            next_value += 1;
            return .{ .value = current_value };
        }

        pub fn eql(lhs: @This(), rhs: @This()) bool {
            return lhs.value == rhs.value;
        }

        pub fn format(self: @This(), writer: *std.Io.Writer) !void {
            try writer.print("{s}: {}", .{ @tagName(tag), self.value });
        }
    };
}
