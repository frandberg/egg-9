//! A parsed rig or clip copied whole into memory of its own — every slice and string — so what runs keeps
//! nothing of the asset's: a reload frees the asset's memory, and a rig playing goes on with its copy.

const std = @import("std");

/// `value` with every slice it reaches, strings included, copied into `arena`.
pub fn copy(arena: std.mem.Allocator, comptime T: type, value: T) std.mem.Allocator.Error!T {
    switch (@typeInfo(T)) {
        .pointer => |pointer| {
            if (pointer.size != .slice) @compileError("only slices are copied, not " ++ @typeName(T));
            const made = try arena.alloc(pointer.child, value.len);
            for (value, made) |item, *copied| copied.* = try copy(arena, pointer.child, item);
            return made;
        },
        .@"struct" => |info| {
            var made: T = undefined;
            inline for (info.field_names) |name| @field(made, name) = try copy(arena, @FieldType(T, name), @field(value, name));
            return made;
        },
        .optional => |optional| return if (value) |inner| try copy(arena, optional.child, inner) else null,
        else => return value,
    }
}

test "a copy shares no memory with what it was copied from" {
    const Part = struct { name: []const u8, points: []const [2]f32, parent: ?[]const u8 };
    var name = "sword".*;
    var points = [_][2]f32{.{ 1, 2 }};
    var parent = "hand".*;
    const original: Part = .{ .name = &name, .points = &points, .parent = &parent };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const copied = try copy(arena.allocator(), Part, original);
    name[0] = 'x';
    points[0][0] = 9;
    parent[0] = 'x';
    try std.testing.expectEqualStrings("sword", copied.name);
    try std.testing.expectEqual(@as(f32, 1), copied.points[0][0]);
    try std.testing.expectEqualStrings("hand", copied.parent.?);
}
