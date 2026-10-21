//! A form for registering a file: its kind, its name and the kind's metadata, each field drawn by its
//! type — what `zig build asset-reg -- add` takes as flags, here as widgets. Written for the vocabulary
//! the metadata uses (`src/tools/asset_registry/CLAUDE.md`: what `args.parseValue` accepts) — enums,
//! bools, numbers, strings and optional strings — with a compile error on any other, so a field of a
//! new type cannot be silently left out of the form.
//!
//! **Not the inspector's reflection**: that one edits authored components, and refuses pointers by
//! design (`src/imgui/CLAUDE.md`); metadata holds strings as slices — a shader's entry point, an
//! atlas's normal map — which this form keeps in buffers of its own.

const std = @import("std");
const asset = @import("asset");
const imgui = @import("imgui_integration");

const ig = imgui.ig;

const MetaDataForm = @This();

value: asset.MetaData = .{ .scene = .{} },
/// The name the asset is registered under; empty takes the one derived from its file.
name: [64:0]u8 = @splat(0),
/// A buffer per string field, in field order, which the metadata's slices point into.
strings: [max_strings][128:0]u8 = @splat(@splat(0)),

const max_strings = 8;

/// Start a form for `kind`: every field at its default — the first of an enum with none, as the command
/// line requires one to be given — and no name.
pub fn reset(self: *MetaDataForm, kind: asset.Kind) void {
    @memset(&self.name, 0);
    self.strings = @splat(@splat(0));
    switch (kind) {
        inline else => |tag| {
            const T = @FieldType(asset.MetaData, @tagName(tag));
            const info = @typeInfo(T).@"struct";
            var value: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attrs, index| {
                @field(value, name) = if (attrs.defaultValue(Field)) |default| default else zeroOf(Field);
                if (comptime isString(Field)) self.storeString(index, @field(value, name));
            }
            self.value = @unionInit(asset.MetaData, @tagName(tag), value);
        },
    }
    self.pointStrings();
}

/// The form's fields; returns whether one changed. Each metadata slice points into this form, so the
/// value is used before the form is reset.
pub fn show(self: *MetaDataForm) bool {
    var changed = false;
    _ = ig.inputTextWithHint("Name", "after its file", &self.name[0], self.name.len + 1, .{});
    switch (self.value) {
        inline else => |*value| {
            const info = @typeInfo(@TypeOf(value.*)).@"struct";
            inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                changed = self.editField(Field, name, &@field(value, name), index) or changed;
            }
        },
    }
    self.pointStrings();
    return changed;
}

/// The name typed, or `null` for the one derived from the file.
pub fn chosenName(self: *const MetaDataForm) ?[]const u8 {
    const typed = std.mem.trim(u8, std.mem.sliceTo(&self.name, 0), " ");
    return if (typed.len == 0) null else typed;
}

fn editField(self: *MetaDataForm, comptime T: type, comptime name: [:0]const u8, value: *T, comptime index: usize) bool {
    const label = comptime imgui.inspector.title(name);
    switch (@typeInfo(T)) {
        .@"enum" => |info| {
            var changed = false;
            if (ig.beginCombo(label, @tagName(value.*), .{})) {
                defer ig.endCombo();
                inline for (info.field_names) |tag| {
                    if (ig.selectableEx(tag, std.mem.eql(u8, tag, @tagName(value.*)), .{}, .{ .x = 0, .y = 0 })) {
                        value.* = @field(T, tag);
                        changed = true;
                    }
                }
            }
            return changed;
        },
        .bool => return ig.checkbox(label, value),
        .float => return ig.dragFloat(label, value),
        .int => {
            var wide: c_int = @intCast(value.*);
            const changed = ig.inputInt(label, &wide);
            value.* = std.math.cast(T, @max(wide, 0)) orelse value.*;
            return changed;
        },
        .pointer => {
            comptime std.debug.assert(isString(T));
            return ig.inputText(label, &self.strings[stringIndex(index)][0], 129, .{});
        },
        .optional => |optional| {
            comptime std.debug.assert(isString(optional.child));
            // Empty is unset, as `none` is on the command line.
            return ig.inputTextWithHint(label, "none", &self.strings[stringIndex(index)][0], 129, .{});
        },
        else => @compileError("the registration form cannot edit a metadata field of type " ++ @typeName(T)),
    }
}

/// Every string field's slice pointed at its buffer, an empty optional one unset.
fn pointStrings(self: *MetaDataForm) void {
    switch (self.value) {
        inline else => |*value| {
            const info = @typeInfo(@TypeOf(value.*)).@"struct";
            inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                if (comptime isString(Field)) {
                    const text = std.mem.sliceTo(&self.strings[stringIndex(index)], 0);
                    @field(value, name) = if (@typeInfo(Field) == .optional) (if (text.len == 0) null else text) else text;
                }
            }
        },
    }
}

fn storeString(self: *MetaDataForm, comptime index: usize, value: anytype) void {
    const text: []const u8 = if (@typeInfo(@TypeOf(value)) == .optional) (value orelse "") else value;
    const buffer = &self.strings[stringIndex(index)];
    const length = @min(text.len, buffer.len);
    @memcpy(buffer[0..length], text[0..length]);
    buffer[length] = 0;
}

/// A field's string buffer: fields are few, so each field's index is its buffer's, and a kind with
/// more than `max_strings` fields before a string is a compile error.
fn stringIndex(comptime index: usize) usize {
    if (index >= max_strings) @compileError("more metadata fields than the form keeps strings for");
    return index;
}

fn isString(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |pointer| pointer.child == u8 and pointer.size == .slice,
        .optional => |optional| isString(optional.child),
        else => false,
    };
}

fn zeroOf(comptime T: type) T {
    return switch (@typeInfo(T)) {
        .@"enum" => |info| @field(T, info.field_names[0]),
        .optional => null,
        .pointer => "",
        else => std.mem.zeroes(T),
    };
}

test "a form starts at each kind's defaults, an enum with none at its first, and its strings point into it" {
    var form: MetaDataForm = .{};
    form.reset(.shader);
    try std.testing.expectEqualStrings("main", form.value.shader.entry_point);
    try std.testing.expect(@backingInt(form.value.shader.stage) == 0);
    try std.testing.expect(form.value.shader.entry_point.ptr == @as([*]const u8, &form.strings[1]));
    form.reset(.atlas);
    try std.testing.expectEqual(@as(?[]const u8, null), form.value.atlas.normal_map);
    try std.testing.expectEqual(@as(f32, 100), form.value.atlas.pixels_per_unit);
    form.reset(.texture);
    try std.testing.expectEqual(asset.texture.ColorSpace.linear, form.value.texture.color_space);
}
