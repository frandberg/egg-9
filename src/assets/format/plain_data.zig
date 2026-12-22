//! What every format's plain data — structs of numbers, bools, enums, strings, optionals, arrays and
//! slices of them — is copied and written as, written once for all of them: a deep copy owning every
//! slice and string (`copy`), equality by content (`isSame`), and JSON on one line with each field
//! left out where it holds its default and each number its shortest decimal (`writeValue`). What a rig
//! file, an engine's copy of one and an editor's file beside it share (`Rig.write`, `Rig.clone`,
//! `engine.rig2d`, the editor's rig document). Pure `std`, as all of `format/` is, so the build and
//! every module above this one reach it.

const std = @import("std");

/// `value` with every slice it reaches, strings included, copied into `arena` — an arena, since the
/// copy is many allocations with no `deinit`, and one that fails part-way leaves what it made there.
pub fn copy(arena: std.mem.Allocator, comptime T: type, value: T) std.mem.Allocator.Error!T {
    switch (@typeInfo(T)) {
        .pointer => |pointer| {
            if (pointer.size != .slice) @compileError("only slices are copied, not " ++ @typeName(T));
            const made = try arena.alloc(pointer.child, value.len);
            for (value, made) |item, *copied| copied.* = try copy(arena, pointer.child, item);
            return made;
        },
        .@"struct" => |info| {
            var made: T = value;
            inline for (info.field_names) |name| @field(made, name) = try copy(arena, @FieldType(T, name), @field(value, name));
            return made;
        },
        .optional => |optional| return if (value) |inner| try copy(arena, optional.child, inner) else null,
        else => return value,
    }
}

/// `value` as JSON on one line: a struct's fields in order, each holding its default left out.
pub fn writeValue(comptime T: type, writer: *std.Io.Writer, value: T) std.Io.Writer.Error!void {
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            try writer.writeAll("{");
            var first = true;
            inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
                const held = @field(value, name);
                const skip = if (comptime attrs.defaultValue(Field)) |default| isSame(Field, held, default) else false;
                if (!skip) {
                    try writer.writeAll(if (first) " \"" ++ name ++ "\": " else ", \"" ++ name ++ "\": ");
                    first = false;
                    try writeValue(Field, writer, held);
                }
            }
            try writer.writeAll(if (first) "}" else " }");
        },
        .optional => |info| if (value) |payload| try writeValue(info.child, writer, payload) else try writer.writeAll("null"),
        .pointer => |info| if (info.child == u8) {
            try std.json.Stringify.encodeJsonString(value, .{}, writer);
        } else {
            try writer.writeAll("[");
            for (value, 0..) |item, index| {
                if (index > 0) try writer.writeAll(", ");
                try writeValue(info.child, writer, item);
            }
            try writer.writeAll("]");
        },
        .array => |info| {
            try writer.writeAll("[");
            for (value, 0..) |item, index| {
                if (index > 0) try writer.writeAll(", ");
                try writeValue(info.child, writer, item);
            }
            try writer.writeAll("]");
        },
        .float => try writeNumber(writer, value),
        .int => try writer.print("{d}", .{value}),
        .bool => try writer.writeAll(if (value) "true" else "false"),
        .@"enum" => try writer.print("\"{t}\"", .{value}),
        else => @compileError("plain data holds no " ++ @typeName(T)),
    }
}

/// The shortest decimal that reads back as `value`, which JSON's number is.
pub fn writeNumber(writer: *std.Io.Writer, value: f32) std.Io.Writer.Error!void {
    try writer.print("{d}", .{value});
}

/// Whether `a` and `b` say the same: text by its bytes, lists by their items, structs by their fields.
pub fn isSame(comptime T: type, a: T, b: T) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_types) |name, Field| {
            if (!isSame(Field, @field(a, name), @field(b, name))) break false;
        } else true,
        .optional => |info| if (a) |x| (if (b) |y| isSame(info.child, x, y) else false) else b == null,
        .pointer => |info| a.len == b.len and for (a, b) |x, y| {
            if (!isSame(info.child, x, y)) break false;
        } else true,
        .array => |info| for (a, b) |x, y| {
            if (!isSame(info.child, x, y)) break false;
        } else true,
        else => a == b,
    };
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
    try std.testing.expect(isSame(Part, original, .{ .name = "xword", .points = &.{.{ 9, 2 }}, .parent = "xand" }));
}

test "plain data is written on one line, a field at its default left out and a number its shortest decimal" {
    const Point = struct { name: []const u8, x: f32 = 0, opacity: f32 = 1, shown: bool = true, kind: enum { a, b } = .a, size: ?[2]f32 = null };
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try writeValue(Point, &out.writer, .{ .name = "tip", .x = 0.1, .shown = false, .kind = .b, .size = .{ 2.5, -3 } });
    try std.testing.expectEqualStrings("{ \"name\": \"tip\", \"x\": 0.1, \"shown\": false, \"kind\": \"b\", \"size\": [2.5, -3] }", out.written());
}
