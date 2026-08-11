const std = @import("std");

pub const Handle = struct {
    index: u32,
    generation: u32,

    pub fn eql(lhs: Handle, rhs: Handle) bool {
        return lhs.index == rhs.index and lhs.generation == rhs.generation;
    }

    pub fn format(self: Handle, writer: *std.Io.Writer) !void {
        try writer.print("graphics_write: {}/{}", .{ self.index, self.generation });
    }
};
