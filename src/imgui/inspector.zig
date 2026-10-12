//! Edit any plain-data value with ImGui widgets chosen by its type, by reflection.
//!
//! The same type walk the scene serializer does (`src/engine/scene/serialize.zig`), aimed at widgets
//! instead of JSON — so whatever a game can put in an authored entity, an editor can edit without the
//! game writing UI for it. The two agree on the vocabulary: `BoundedString` and `Uuid` are recognised
//! by type identity, unions must be tagged, and pointers have no representation.
//!
//! Not a schema system. A field's widget comes from its type alone, plus one naming convention: a
//! `Vec4f` called `tint` or `color` gets a colour picker. Ranges, tooltips and hiding a field are what
//! schema export (a listed next step for scenes) would add.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const c = @import("cimgui");

/// Edit `value` in place under `label`. Returns whether anything changed this frame.
pub fn edit(comptime T: type, comptime label: [:0]const u8, value: *T) bool {
    if (comptime isBoundedString(T)) return editText(T, label, value);
    if (comptime isUuid(T)) return editUuid(T, label, value);
    if (comptime vectorLength(T)) |n| return editVector(n, label, value);

    switch (@typeInfo(T)) {
        .bool => return c.igCheckbox(label, value),
        .float => {
            if (T != f32) @compileError(label ++ ": only f32 floats have a widget");
            return c.igDragFloat(label, value, 0.01, 0, 0, "%.3f", 0);
        },
        .int => return c.igInputScalar(label, dataType(T), value, null, null, null, 0),
        .@"enum" => |info| {
            var changed = false;
            if (c.igBeginCombo(label, @tagName(value.*), 0)) {
                inline for (info.field_names) |field_name| {
                    const selected = value.* == @field(T, field_name);
                    if (c.igSelectable_Bool(field_name, selected, 0, .{ .x = 0, .y = 0 })) {
                        changed = changed or !selected;
                        value.* = @field(T, field_name);
                    }
                }
                c.igEndCombo();
            }
            return changed;
        },
        .optional => |info| {
            c.igPushID_Str(label);
            defer c.igPopID();
            var present = value.* != null;
            var changed = false;
            if (c.igCheckbox(label, &present)) {
                value.* = if (present) defaultValue(info.child) else null;
                changed = true;
            }
            if (value.*) |*inner| {
                c.igIndent(0);
                changed = edit(info.child, label, inner) or changed;
                c.igUnindent(0);
            }
            return changed;
        },
        .@"union" => |info| {
            if (info.tag_type == null) @compileError(label ++ ": an untagged union cannot say which field is live");
            c.igPushID_Str(label);
            defer c.igPopID();
            var changed = false;
            if (c.igBeginCombo(label, @tagName(std.meta.activeTag(value.*)), 0)) {
                inline for (info.field_names, info.field_types) |field_name, FieldType| {
                    const selected = std.meta.activeTag(value.*) == @field(info.tag_type.?, field_name);
                    if (c.igSelectable_Bool(field_name, selected, 0, .{ .x = 0, .y = 0 }) and !selected) {
                        value.* = @unionInit(T, field_name, defaultValue(FieldType));
                        changed = true;
                    }
                }
                c.igEndCombo();
            }
            switch (value.*) {
                inline else => |*payload| {
                    if (@TypeOf(payload.*) != void) {
                        c.igIndent(0);
                        changed = editFields(@TypeOf(payload.*), payload) or changed;
                        c.igUnindent(0);
                    }
                },
            }
            return changed;
        },
        .@"struct" => {
            var changed = false;
            if (c.igTreeNodeEx_Str(label, c.ImGuiTreeNodeFlags_DefaultOpen)) {
                changed = editFields(T, value);
                c.igTreePop();
            }
            return changed;
        },
        .array => |info| {
            var changed = false;
            if (c.igTreeNodeEx_Str(label, 0)) {
                for (value, 0..) |*element, index| {
                    c.igPushID_Int(@intCast(index));
                    changed = edit(info.child, "##element", element) or changed;
                    c.igPopID();
                }
                c.igTreePop();
            }
            return changed;
        },
        .pointer => @compileError(label ++ ": a pointer is an address and has no editable representation"),
        else => {
            c.igTextDisabled("%s: %s (no widget)", label.ptr, @typeName(T).ptr);
            return false;
        },
    }
}

/// A struct's fields, one widget each, without a tree node around them — the top level of an entity,
/// or a union payload already introduced by its combo.
pub fn editFields(comptime T: type, value: *T) bool {
    const info = @typeInfo(T);
    if (info != .@"struct") {
        // A union payload that is not a struct (`circle: f32`) is edited as itself.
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
fn defaultValue(comptime T: type) T {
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
    if (!c.igInputText(label, &buffer, buffer.len, 0, null, null)) return false;
    // Cannot overflow: the buffer holds at most `capacity` bytes plus the terminator.
    value.set(std.mem.sliceTo(&buffer, 0)) catch unreachable;
    return true;
}

/// A uuid as its text, committed only when what is typed parses — a half-typed uuid is not a value.
fn editUuid(comptime T: type, comptime label: [:0]const u8, value: *T) bool {
    var buffer: [37]u8 = undefined;
    _ = std.fmt.bufPrintSentinel(&buffer, "{f}", .{value.*}, 0) catch unreachable;
    if (!c.igInputText(label, &buffer, buffer.len, c.ImGuiInputTextFlags_CharsNoBlank, null, null)) return false;
    const parsed = T.parse(std.mem.sliceTo(&buffer, 0)) catch return false;
    if (parsed.eql(value.*)) return false;
    value.* = parsed;
    return true;
}

fn editVector(comptime n: comptime_int, comptime label: [:0]const u8, value: anytype) bool {
    const components: [*]f32 = @ptrCast(value);
    if (n == 4 and (std.mem.eql(u8, label, "tint") or std.mem.eql(u8, label, "color"))) {
        return c.igColorEdit4(label, components, 0);
    }
    return switch (n) {
        2 => c.igDragFloat2(label, components, 0.01, 0, 0, "%.3f", 0),
        3 => c.igDragFloat3(label, components, 0.01, 0, 0, "%.3f", 0),
        4 => c.igDragFloat4(label, components, 0.01, 0, 0, "%.3f", 0),
        else => unreachable,
    };
}

/// 2, 3 or 4 for the engine's `f32` vectors, which are `extern`-compatible structs of consecutive
/// `x, y[, z[, w]]` fields — so one pointer to `x` is a `float[n]` to ImGui. `null` for anything else.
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

fn dataType(comptime T: type) c.ImGuiDataType {
    return switch (T) {
        i8 => c.ImGuiDataType_S8,
        u8 => c.ImGuiDataType_U8,
        i16 => c.ImGuiDataType_S16,
        u16 => c.ImGuiDataType_U16,
        i32 => c.ImGuiDataType_S32,
        u32 => c.ImGuiDataType_U32,
        i64 => c.ImGuiDataType_S64,
        u64 => c.ImGuiDataType_U64,
        else => @compileError(@typeName(T) ++ " has no ImGui data type"),
    };
}

test "vectors are recognised by type, and their components are consecutive" {
    try std.testing.expectEqual(@as(?comptime_int, 3), comptime vectorLength(math.Vec3f));
    try std.testing.expectEqual(@as(?comptime_int, null), comptime vectorLength(struct { x: f32, y: f32 }));
    // The `[*]f32` cast in `editVector` is only sound if the fields sit back to back.
    try std.testing.expectEqual(@as(usize, 12), @offsetOf(math.Vec4f, "w"));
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
