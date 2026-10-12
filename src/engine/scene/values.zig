//! Walks over authored values besides saving and loading them: comparing two, remapping the entity
//! references inside one, a starting value for a type, and carrying one value's edit to another.
//!
//! The same type vocabulary as `serialize.zig` — leaves, optionals, arrays, structs, tagged unions,
//! `BoundedString`/`BoundedArray` by identity, uuids and asset handles as values — so anything that
//! can be in a scene can be compared and remapped, and nothing else compiles.

const std = @import("std");
const utils = @import("utils");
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

/// A starting value for a component added or a variant switched to: each struct field's own default
/// where it declares one, the first variant of a union, `null`, and zero for the rest — an empty
/// string, 0.0, `false`. `std.mem.zeroes` refuses a tagged union, which is the common case: turning on
/// an optional collider produces one.
pub fn defaultValue(comptime T: type) T {
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            var value: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                @field(value, field_name) = if (comptime attrs.defaultValue(FieldType)) |default| default else defaultValue(FieldType);
            }
            return value;
        },
        .@"union" => |info| return @unionInit(T, info.field_names[0], defaultValue(info.field_types[0])),
        .optional => return null,
        .@"enum" => |info| return @field(T, info.field_names[0]),
        else => return std.mem.zeroes(T),
    }
}

/// Make `target` what an edit made of another value: every leaf of `after` that differs from
/// `before` is copied, and nothing else. How one edit applies to every selected entity — move one
/// along X, and each moves to that X while keeping its own Y, as in Unity — rather than making them
/// all copies of the one edited.
///
/// A leaf is a scalar, an enum, a string, a uuid or a bounded list — a vector or a colour is walked,
/// so one axis or one channel carries alone. A union whose variant changed, or whose variant the
/// target does not have, is copied whole; so is an optional turned on or off. Values compare by
/// `eql`, so an unchanged name with a different undefined tail is no change.
///
/// Here rather than in an editor's inspector, where it was written: it is a walk over authored
/// values, like `eql`, and knows nothing of widgets.
pub fn copyChanged(comptime T: type, before: *const T, after: *const T, target: *T) void {
    if (comptime isLeaf(T)) {
        if (!eql(T, before.*, after.*)) target.* = after.*;
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_attrs) |field_name, attrs| {
            if (attrs.@"comptime") continue;
            copyChanged(@FieldType(T, field_name), &@field(before, field_name), &@field(after, field_name), &@field(target, field_name));
        },
        .@"union" => {
            if (eql(T, before.*, after.*)) return;
            const tag = std.meta.activeTag(after.*);
            if (std.meta.activeTag(before.*) != tag or std.meta.activeTag(target.*) != tag) {
                target.* = after.*;
                return;
            }
            switch (after.*) {
                inline else => |*payload, known| {
                    const name = @tagName(known);
                    copyChanged(@TypeOf(payload.*), &@field(before.*, name), payload, &@field(target.*, name));
                },
            }
        },
        .optional => |info| {
            if (before.* != null and after.* != null and target.* != null) {
                copyChanged(info.child, &before.*.?, &after.*.?, &target.*.?);
            } else if (!eql(T, before.*, after.*)) target.* = after.*;
        },
        .array => |info| for (before, after, target) |*b, *a, *t| copyChanged(info.child, b, a, t),
        else => comptime unreachable,
    }
}

/// Copied whole by `copyChanged`: no fields worth carrying one at a time.
fn isLeaf(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => utils.isBoundedString(T) or utils.isBoundedArray(T) or utils.isUuid(T) or std.meta.hasFn(T, "jsonStringify"),
        .@"union", .optional, .array => false,
        else => true,
    };
}

const TestVec = struct { x: f32, y: f32 };
const TestShape = union(enum) { circle: struct { radius: f32 }, box: struct { half: TestVec } };

test "a default value takes declared defaults and the first union variant" {
    const Shape = union(enum) { circle: struct { radius: f32 = 1 }, box: struct { w: f32 } };
    const Thing = struct { shape: Shape, offset: TestVec = .{ .x = 3, .y = 4 }, name: utils.BoundedString(4) };
    const thing = defaultValue(Thing);
    try std.testing.expectEqual(@as(f32, 1), thing.shape.circle.radius);
    try std.testing.expectEqual(@as(f32, 3), thing.offset.x);
    try std.testing.expectEqualStrings("", thing.name.text());
}

test "an edit carries to another value only the leaf it changed" {
    const Thing = struct { position: TestVec, rotation: f32 = 0, name: utils.BoundedString(8), shape: TestShape, flag: ?TestVec };
    const before = Thing{
        .position = .{ .x = 1, .y = 2 },
        .name = try .fromText("one"),
        .shape = .{ .box = .{ .half = .{ .x = 1, .y = 1 } } },
        .flag = .{ .x = 0, .y = 0 },
    };
    // Y moved, the box widened, the optional's X changed.
    var after = before;
    after.position.y = 5;
    after.shape.box.half.x = 4;
    after.flag.?.x = 9;

    var target = Thing{
        .position = .{ .x = 7, .y = 8 },
        .rotation = 2,
        .name = try .fromText("two"),
        .shape = .{ .box = .{ .half = .{ .x = 2, .y = 3 } } },
        .flag = .{ .x = 6, .y = 6 },
    };
    copyChanged(Thing, &before, &after, &target);
    try std.testing.expectEqual(TestVec{ .x = 7, .y = 5 }, target.position);
    try std.testing.expectEqual(@as(f32, 2), target.rotation);
    try std.testing.expectEqualStrings("two", target.name.text());
    try std.testing.expectEqual(TestVec{ .x = 4, .y = 3 }, target.shape.box.half);
    try std.testing.expectEqual(TestVec{ .x = 9, .y = 6 }, target.flag.?);
}

test "a union switched to another variant, or edited in one the target lacks, is copied whole" {
    const box: TestShape = .{ .box = .{ .half = .{ .x = 1, .y = 1 } } };
    var target: TestShape = .{ .circle = .{ .radius = 3 } };
    var widened = box;
    widened.box.half.x = 2;
    copyChanged(TestShape, &box, &widened, &target);
    try std.testing.expectEqual(widened, target);

    const circle: TestShape = .{ .circle = .{ .radius = 0.5 } };
    target = .{ .box = .{ .half = .{ .x = 7, .y = 7 } } };
    copyChanged(TestShape, &box, &circle, &target);
    try std.testing.expectEqual(circle, target);
}
