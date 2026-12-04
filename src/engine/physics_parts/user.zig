//! What a simulation's `User` — the value an app hands each body back with — is compared by.

const std = @import("std");

/// Whether `a` and `b` are the same user: by the type's own `eql` where it has one — an entity handle,
/// a uuid, whose bytes may differ where their meaning does not — else by value.
pub fn isSameUser(comptime User: type, a: User, b: User) bool {
    return switch (@typeInfo(User)) {
        .@"struct", .@"union", .@"enum", .@"opaque" => if (@hasDecl(User, "eql")) a.eql(b) else std.meta.eql(a, b),
        else => std.meta.eql(a, b),
    };
}

test "a user is compared by its own eql where it has one, else by value" {
    // Equal by its own rule — the first byte alone — though the rest differs.
    const Tagged = struct {
        bytes: [2]u8,
        pub fn eql(a: @This(), b: @This()) bool {
            return a.bytes[0] == b.bytes[0];
        }
    };
    try std.testing.expect(isSameUser(Tagged, .{ .bytes = .{ 1, 2 } }, .{ .bytes = .{ 1, 3 } }));
    try std.testing.expect(!isSameUser(Tagged, .{ .bytes = .{ 1, 2 } }, .{ .bytes = .{ 2, 2 } }));
    try std.testing.expect(isSameUser(u32, 7, 7));
    try std.testing.expect(!isSameUser(u32, 7, 8));
}
