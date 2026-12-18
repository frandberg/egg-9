//! Walks over authored values besides saving and loading them: comparing two, remapping the entity
//! references inside one, and a starting value for a type.
//!
//! The same type vocabulary as `serialize.zig` — leaves, optionals, arrays, structs, tagged unions,
//! `BoundedString`/`BoundedArray` by identity, uuids and asset handles as values — so anything that
//! can be in a scene can be compared and remapped, and nothing else compiles.

const std = @import("std");
const utils = @import("utils");
const EntityUuid = @import("asset").EntityUuid;

/// Whether two authored values hold the same data.
///
/// **Not `std.meta.eql`**, which compares every byte of a struct: a `BoundedString`'s unused tail is
/// `undefined`, so two names reading "crate" can differ there and compare unequal — a check for a
/// change would see one where there was none. Containers compare their live items only, and the walk goes inside
/// them, so a string in a list is compared as a string too.
pub fn eql(comptime T: type, a: T, b: T) bool {
    if (comptime utils.isBoundedString(T)) return a.eql(b);
    if (comptime utils.isBoundedArray(T)) {
        if (a.len != b.len) return false;
        for (a.constSlice(), b.constSlice()) |x, y| if (!eql(T.Element, x, y)) return false;
        return true;
    }
    // A uuid, an asset handle: a plain value with its own text form, compared whole.
    if (comptime std.meta.hasFn(T, "jsonStringify")) return std.meta.eql(a, b);

    switch (@typeInfo(T)) {
        .void => return true,
        .bool, .int, .float, .@"enum" => return a == b,
        .optional => |info| {
            if (a == null or b == null) return a == null and b == null;
            return eql(info.child, a.?, b.?);
        },
        .array => |info| {
            for (a, b) |x, y| if (!eql(info.child, x, y)) return false;
            return true;
        },
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
                if (attrs.@"comptime") continue;
                if (!eql(Field, @field(a, name), @field(b, name))) return false;
            }
            return true;
        },
        .@"union" => {
            if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
            switch (a) {
                inline else => |payload, tag| return eql(@TypeOf(payload), payload, @field(b, @tagName(tag))),
            }
        },
        else => @compileError("entities.eql: " ++ @typeName(T) ++ " is not a value a scene can hold"),
    }
}

/// Rewrite every `EntityUuid` in `value` that `renamed` has an entry for, and leave the rest.
///
/// What copying a set of entities under fresh uuids needs: a reference *within* the set must follow its
/// target to the copy, and one to an entity outside the set must keep pointing where it did.
pub fn remapEntityUuids(comptime T: type, value: *T, renamed: *const std.AutoHashMapUnmanaged(EntityUuid, EntityUuid)) void {
    if (T == EntityUuid) {
        if (renamed.get(value.*)) |copy| value.* = copy;
        return;
    }
    if (comptime utils.isBoundedString(T)) return;
    if (comptime utils.isBoundedArray(T)) {
        for (value.slice()) |*item| remapEntityUuids(T.Element, item, renamed);
        return;
    }
    // A value holding references the walk cannot see — a game's components, as JSON — remaps its own.
    if (comptime std.meta.hasMethod(T, "remapEntityUuids")) return value.remapEntityUuids(renamed);
    if (comptime std.meta.hasFn(T, "jsonStringify")) return;

    switch (@typeInfo(T)) {
        .void, .bool, .int, .float, .@"enum" => {},
        .optional => |info| if (value.*) |*payload| remapEntityUuids(info.child, payload, renamed),
        .array => |info| for (value) |*item| remapEntityUuids(info.child, item, renamed),
        .@"struct" => |info| inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attrs| {
            if (attrs.@"comptime") continue;
            remapEntityUuids(Field, &@field(value, name), renamed);
        },
        .@"union" => switch (value.*) {
            inline else => |*payload| remapEntityUuids(@TypeOf(payload.*), payload, renamed),
        },
        else => @compileError("Store.insertCopies: " ++ @typeName(T) ++ " is not a value a scene can hold"),
    }
}

/// A starting value for a component added or a variant switched to: each struct field's own default
/// where it declares one, the first variant of a union, `null`, and zero for the rest — an empty
/// string, 0.0, `false`. Not `std.mem.zeroes`, which refuses a tagged union, and a component often
/// holds one (a collider's shape).
pub fn makeDefault(comptime T: type) T {
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            var value: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                @field(value, field_name) = if (comptime attrs.defaultValue(FieldType)) |default| default else makeDefault(FieldType);
            }
            return value;
        },
        .@"union" => |info| return @unionInit(T, info.field_names[0], makeDefault(info.field_types[0])),
        .optional => return null,
        .@"enum" => |info| return @field(T, info.field_names[0]),
        else => return std.mem.zeroes(T),
    }
}

const TestVec = struct { x: f32, y: f32 };

test "a default value takes declared defaults and the first union variant" {
    const Shape = union(enum) { circle: struct { radius: f32 = 1 }, box: struct { w: f32 } };
    const Thing = struct { shape: Shape, offset: TestVec = .{ .x = 3, .y = 4 }, name: utils.BoundedString(4) };
    const thing = makeDefault(Thing);
    try std.testing.expectEqual(@as(f32, 1), thing.shape.circle.radius);
    try std.testing.expectEqual(@as(f32, 3), thing.offset.x);
    try std.testing.expectEqualStrings("", thing.name.text());
}
