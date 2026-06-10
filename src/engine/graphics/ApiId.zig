const std = @import("std");

const ApiId = @This();

id: u64,
name: []const u8,

pub const none = ApiId{
    .id = 0,
    .name = "None",
};

pub fn eql(self: ApiId, other: ApiId) bool {
    return self.id == other.id;
}

pub fn format(self: @This(), writer: std.io.Writer) !void {
    try writer.print("{s}", .{self.name});
}
pub fn generate(comptime name: @EnumLiteral(), comptime unique_string: []const u8) ApiId {
    const id = std.hash.Wyhash.hash(0, unique_string);
    return .{
        .id = id,
        .name = @tagName(name),
    };
}
