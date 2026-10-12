//! Walks over authored values besides saving and loading them: comparing two, and remapping the entity
//! references inside one.
//!
//! The same type vocabulary as `serialize.zig` — leaves, optionals, arrays, structs, tagged unions,
//! `BoundedString`/`BoundedArray` by identity, uuids and asset handles as values — so anything that
//! can be in a scene can be compared and remapped, and nothing else compiles.

const std = @import("std");
const serialize = @import("serialize.zig");
const EntityUuid = @import("scene.zig").EntityUuid;

/// Whether two authored values hold the same data.
///
/// **Not `std.meta.eql`**, which compares every byte of a struct: a `BoundedString`'s unused tail is
/// `undefined`, so two names reading "crate" can differ there and compare unequal — an editor would
/// see an edit where there was none. Containers compare their live items only, and the walk goes inside
/// them, so a string in a list is compared as a string too.
pub fn eql(comptime T: type, a: T, b: T) bool {
    if (comptime serialize.isBoundedString(T)) return a.eql(b);
    if (comptime serialize.isBoundedArray(T)) {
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
        else => @compileError("scene.eql: " ++ @typeName(T) ++ " is not a value a scene can hold"),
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
    if (comptime serialize.isBoundedString(T)) return;
    if (comptime serialize.isBoundedArray(T)) {
        for (value.slice()) |*item| remapEntityUuids(T.Element, item, renamed);
        return;
    }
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
        else => @compileError("scene.remapEntityUuids: " ++ @typeName(T) ++ " is not a value a scene can hold"),
    }
}
