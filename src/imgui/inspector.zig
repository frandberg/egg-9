//! Edit any plain-data value with ImGui widgets chosen by its type, by reflection.
//!
//! The same type walk the scene serializer does (`src/engine/scene/serialize.zig`), aimed at widgets
//! instead of JSON — so whatever a game can put in an authored entity, an editor can edit without the
//! game writing UI for it. The two agree on the vocabulary: `BoundedString` and `Uuid` are recognised
//! by type identity, unions must be tagged, and pointers have no representation.
//!
//! Not a schema system. A field's widget comes from its type alone — a `math.Color` gets a colour
//! picker because it is a `Color`, never because of what the field is called. Ranges, tooltips and
//! hiding a field are what schema export (a listed next step for scenes) would add.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const ig = @import("dear_imgui");

/// Edit `value` in place under `label`. Returns whether anything changed this frame.
pub fn edit(comptime T: type, comptime label: [:0]const u8, value: *T) bool {
    switch (comptime special(T)) {
        .text => return editText(T, label, value),
        .uuid => return editUuid(T, label, value),
        .color => return ig.colorEdit4(label, @ptrCast(value), .{}),
        .vector => return editVector(comptime vectorLength(T).?, label, value),
        .none => {},
    }

    switch (@typeInfo(T)) {
        .bool => return ig.checkbox(label, value),
        .float => {
            if (T != f32) @compileError(label ++ ": only f32 floats have a widget");
            return ig.dragFloatEx(label, value, 0.01, 0, 0, "%.3f", .{});
        },
        .int => return ig.inputScalar(label, dataType(T), value),
        .@"enum" => |info| {
            var changed = false;
            if (ig.beginCombo(label, @tagName(value.*), .{})) {
                inline for (info.field_names) |field_name| {
                    const selected = value.* == @field(T, field_name);
                    if (ig.selectableEx(field_name, selected, .{}, .{ .x = 0, .y = 0 })) {
                        changed = changed or !selected;
                        value.* = @field(T, field_name);
                    }
                }
                ig.endCombo();
            }
            return changed;
        },
        .optional => |info| {
            ig.pushID(label);
            defer ig.popID();
            var present = value.* != null;
            var changed = false;
            if (ig.checkbox(label, &present)) {
                value.* = if (present) defaultValue(info.child) else null;
                changed = true;
            }
            if (value.*) |*inner| {
                ig.indent();
                changed = edit(info.child, label, inner) or changed;
                ig.unindent();
            }
            return changed;
        },
        .@"union" => |info| {
            if (info.tag_type == null) @compileError(label ++ ": an untagged union cannot say which field is live");
            ig.pushID(label);
            defer ig.popID();
            var changed = false;
            if (ig.beginCombo(label, @tagName(std.meta.activeTag(value.*)), .{})) {
                inline for (info.field_names, info.field_types) |field_name, FieldType| {
                    const selected = std.meta.activeTag(value.*) == @field(info.tag_type.?, field_name);
                    if (ig.selectableEx(field_name, selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                        value.* = @unionInit(T, field_name, defaultValue(FieldType));
                        changed = true;
                    }
                }
                ig.endCombo();
            }
            switch (value.*) {
                inline else => |*payload| {
                    if (@TypeOf(payload.*) != void) {
                        ig.indent();
                        changed = editFields(@TypeOf(payload.*), payload) or changed;
                        ig.unindent();
                    }
                },
            }
            return changed;
        },
        .@"struct" => {
            var changed = false;
            if (ig.treeNodeEx(label, .{ .default_open = true })) {
                changed = editFields(T, value);
                ig.treePop();
            }
            return changed;
        },
        .array => |info| {
            var changed = false;
            if (ig.treeNodeEx(label, .{})) {
                for (value, 0..) |*element, index| {
                    ig.pushIDInt(@intCast(index));
                    changed = edit(info.child, "##element", element) or changed;
                    ig.popID();
                }
                ig.treePop();
            }
            return changed;
        },
        .pointer => @compileError(label ++ ": a pointer is an address and has no editable representation"),
        else => {
            ig.textDisabled("%s: %s (no widget)", label.ptr, @typeName(T).ptr);
            return false;
        },
    }
}

/// A struct's fields, one widget each, without a tree node around them — the top level of an entity,
/// or a union payload already introduced by its combo.
pub fn editFields(comptime T: type, value: *T) bool {
    const info = @typeInfo(T);
    if (info != .@"struct" or comptime special(T) != .none) {
        // A union payload or a component that is not a plain struct — `circle: f32`, an enum, a
        // `BoundedString` name, a colour — is edited as itself, not walked field by field.
        return edit(T, "value", value);
    }
    var changed = false;
    const fields = info.@"struct";
    inline for (fields.field_names, fields.field_types, fields.field_attrs) |field_name, FieldType, attrs| {
        if (attrs.@"comptime") continue;
        changed = edit(FieldType, field_name, &@field(value, field_name)) or changed;
    }
    return changed;
}

/// A starting value for a field turned on or a union variant switched to: each struct field's own
/// default where it declares one, the first variant of a union, `null`, and zero for the rest — an
/// empty string, 0.0, `false`. `std.mem.zeroes` refuses a tagged union, which is the common case here.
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

fn editText(comptime T: type, comptime label: [:0]const u8, value: *T) bool {
    var buffer: [T.capacity + 1]u8 = undefined;
    const current = value.text();
    @memcpy(buffer[0..current.len], current);
    buffer[current.len] = 0;
    if (!ig.inputText(label, &buffer[0], buffer.len, .{})) return false;
    // Cannot overflow: the buffer holds at most `capacity` bytes plus the terminator.
    value.set(std.mem.sliceTo(&buffer, 0)) catch unreachable;
    return true;
}

/// A uuid as its text, committed only when what is typed parses — a half-typed uuid is not a value.
fn editUuid(comptime T: type, comptime label: [:0]const u8, value: *T) bool {
    var buffer: [37]u8 = undefined;
    _ = std.fmt.bufPrintSentinel(&buffer, "{f}", .{value.*}, 0) catch unreachable;
    if (!ig.inputText(label, &buffer[0], buffer.len, .{ .chars_no_blank = true })) return false;
    const parsed = T.parse(std.mem.sliceTo(&buffer, 0)) catch return false;
    if (parsed.eql(value.*)) return false;
    value.* = parsed;
    return true;
}

fn editVector(comptime n: comptime_int, comptime label: [:0]const u8, value: anytype) bool {
    const components: *[n]f32 = @ptrCast(value);
    return switch (n) {
        2 => ig.dragFloat2Ex(label, components, 0.01, 0, 0, "%.3f", .{}),
        3 => ig.dragFloat3Ex(label, components, 0.01, 0, 0, "%.3f", .{}),
        4 => ig.dragFloat4Ex(label, components, 0.01, 0, 0, "%.3f", .{}),
        else => unreachable,
    };
}

/// The types with a widget of their own, recognised by identity before the structural walk — each is
/// a struct, and would otherwise be edited field by field.
const Special = enum { none, text, uuid, color, vector };

fn special(comptime T: type) Special {
    if (isBoundedString(T)) return .text;
    if (isUuid(T)) return .uuid;
    if (T == math.Color) return .color;
    if (vectorLength(T) != null) return .vector;
    return .none;
}

/// 2, 3 or 4 for the engine's `f32` vectors, which are `extern`-compatible structs of consecutive
/// `x, y[, z[, w]]` fields — so one pointer to `x` is a `[n]f32` to ImGui. `null` for anything else.
fn vectorLength(comptime T: type) ?comptime_int {
    if (T == math.Vec2f) return 2;
    if (T == math.Vec3f) return 3;
    if (T == math.Vec4f) return 4;
    return null;
}

fn isBoundedString(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "capacity") or @hasDecl(T, "Element")) return false;
    return T == utils.BoundedString(T.capacity);
}

fn isUuid(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "uuid_tag")) return false;
    return T == utils.Uuid(T.uuid_tag);
}

fn dataType(comptime T: type) ig.DataType {
    return switch (T) {
        i8 => .s8,
        u8 => .u8,
        i16 => .s16,
        u16 => .u16,
        i32 => .s32,
        u32 => .u32,
        i64 => .s64,
        u64 => .u64,
        else => @compileError(@typeName(T) ++ " has no ImGui data type"),
    };
}

test "vectors are recognised by type, and their components are consecutive" {
    try std.testing.expectEqual(@as(?comptime_int, 3), comptime vectorLength(math.Vec3f));
    try std.testing.expectEqual(@as(?comptime_int, null), comptime vectorLength(struct { x: f32, y: f32 }));
    // The `[*]f32` cast in `editVector` is only sound if the fields sit back to back.
    try std.testing.expectEqual(@as(usize, 12), @offsetOf(math.Vec4f, "w"));
}

test "a colour is a `Color`, not a four-vector with a colour's name" {
    // A `Vec4f` stays a vector whatever its field is called — the name guess this replaced turned any
    // `Vec4f` named `tint` into a colour and any other into four sliders. And the picker is handed a
    // `Color` as the `[4]f32` it takes, so the layout is pinned too.
    try std.testing.expectEqual(Special.color, comptime special(math.Color));
    try std.testing.expectEqual(Special.vector, comptime special(math.Vec4f));
    try std.testing.expectEqual(Special.none, comptime special(struct { r: f32, g: f32, b: f32, a: f32 }));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(math.Color));
    try std.testing.expectEqual(@as(usize, 12), @offsetOf(math.Color, "a"));
}

test "bounded strings and uuids are recognised by identity, not by shape" {
    try std.testing.expect(comptime isBoundedString(utils.BoundedString(8)));
    try std.testing.expect(comptime !isBoundedString(utils.BoundedArray(u8, 8)));
    try std.testing.expect(comptime isUuid(utils.Uuid(.entity)));
    try std.testing.expect(comptime !isUuid(struct { value: u128 }));
}

test "a default value takes declared defaults and the first union variant" {
    const Shape = union(enum) { circle: struct { radius: f32 = 1 }, box: struct { w: f32 } };
    const Thing = struct { shape: Shape, offset: math.Vec2f = .{ .x = 3, .y = 4 }, name: utils.BoundedString(4) };
    const thing = defaultValue(Thing);
    try std.testing.expectEqual(@as(f32, 1), thing.shape.circle.radius);
    try std.testing.expectEqual(@as(f32, 3), thing.offset.x);
    try std.testing.expectEqualStrings("", thing.name.text());
}
