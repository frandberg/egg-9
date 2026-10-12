//! Edit any plain-data value with ImGui widgets chosen by its type: the app's own widgets where it
//! has some, panels of the engine's for the engine's components, reflection for the rest.
//!
//! The reflection is the same type walk the scene serializer does (`src/engine/scene/serialize.zig`),
//! aimed at widgets instead of JSON — so whatever a game can put in an authored entity, an editor can
//! edit without the game writing UI for it. The two agree on the vocabulary: `BoundedString` and
//! `Uuid` are recognised by type identity, unions must be tagged, and pointers have no
//! representation.
//!
//! **A type's widget comes from its type alone** — a `math.Color` gets a colour picker because it is a
//! `Color`, a `scene.Transform` its position, angle and scale because it is a `Transform`, never
//! because of what a field is called. Ranges, tooltips and hiding a field are what schema export (a
//! listed next step for scenes) would add.
//!
//! **Fields are rows of a two-column table, the label left and the widget filling the right**, the
//! property grid every inspector converges on: labels line up whatever their length, and widgets get
//! the width rather than sharing it with a label after them. A struct within a struct is a row that
//! opens, its fields indented under it.

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const engine = @import("egg-9");
const ig = @import("dear_imgui");

const Transform = engine.scene.Transform;
const BodyDesc = engine.physics.BodyDesc;

/// An inspector whose widgets for some types are the app's own — an editor's sprite picker, which
/// knows the game's atlases.
///
/// `Overrides` declares
///
/// ```zig
/// pub fn handles(comptime T: type) bool
/// pub fn edit(self: *Overrides, comptime T: type, label: ?[:0]const u8, value: *T) bool
/// ```
///
/// and `edit` draws the field: one `row` for a value that is one widget, or rows under
/// `beginGroup(label)` for one that is several; a `null` label is the whole of what is being edited (a
/// component under its header), drawn as rows with no group. It returns whether anything changed.
/// `void` overrides nothing.
///
/// **Overrides are asked at every level of the walk**, before the built-in panels and before
/// reflection, so an app's widget for a `SpriteRef` appears wherever one is — inside the engine's
/// `Sprite`, inside a game's own component — not only where a component *is* one. Asking only at the
/// top was the obvious first version and the test fails against it.
pub fn Inspector(comptime Overrides: type) type {
    if (Overrides != void and !(@hasDecl(Overrides, "handles") and @hasDecl(Overrides, "edit"))) {
        @compileError(@typeName(Overrides) ++ " must declare handles(comptime T: type) bool and edit(self, comptime T, label: ?[:0]const u8, value: *T) bool");
    }
    return struct {
        const Self = @This();

        overrides: if (Overrides == void) void else *Overrides,

        /// All of `value` as a table of its fields — a component under its header. Returns whether
        /// anything changed this frame.
        pub fn editFields(self: Self, comptime T: type, value: *T) bool {
            if (comptime oneWidget(T)) {
                // One widget — a name, a colour — needs no label beside the header that names it.
                ig.setNextItemWidth(fill_width);
                return self.widget(T, value);
            }
            if (!beginTable()) return false;
            defer ig.endTable();
            return self.field(T, null, value);
        }

        /// `value` as the field `label`, in the table `editFields` opened — for an override drawing a
        /// field it has no widget of its own for.
        pub fn edit(self: Self, comptime T: type, label: [:0]const u8, value: *T) bool {
            return self.field(T, label, value);
        }

        fn overridden(comptime T: type) bool {
            return Overrides != void and Overrides.handles(T);
        }

        /// Drawn as one widget in one row, as opposed to fields of its own. Never an overridden type,
        /// nor an optional of one: the app's widget draws its own rows, so it cannot sit after a
        /// checkbox on one line.
        fn oneWidget(comptime T: type) bool {
            if (overridden(T)) return false;
            if (special(T) != .none) return true;
            return switch (@typeInfo(T)) {
                .bool, .float, .int, .@"enum" => true,
                .optional => |info| oneWidget(info.child),
                else => false,
            };
        }

        fn field(self: Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
            if (label) |text| ig.pushID(text);
            defer if (label != null) ig.popID();

            if (comptime overridden(T)) return self.overrides.edit(T, label, value);
            if (T == Transform) return editTransform(label, value);
            if (T == BodyDesc) return editBody(label, value);
            if (comptime oneWidget(T)) {
                row(label orelse "Value");
                return self.widget(T, value);
            }

            switch (@typeInfo(T)) {
                .optional => |info| {
                    // A composite behind a checkbox: the checkbox is the row, the value's fields sit
                    // indented under it while it is ticked.
                    row(label orelse "Value");
                    var present = value.* != null;
                    var changed = false;
                    if (ig.checkbox("##present", &present)) {
                        value.* = if (present) defaultValue(info.child) else null;
                        changed = true;
                    }
                    if (value.*) |*inner| {
                        ig.indent();
                        defer ig.unindent();
                        changed = self.field(info.child, null, inner) or changed;
                    }
                    return changed;
                },
                .@"union" => |info| {
                    if (info.tag_type == null) @compileError(@typeName(T) ++ ": an untagged union cannot say which field is live");
                    row(label orelse "Kind");
                    var changed = false;
                    if (ig.beginCombo("##variant", titleOfTag(std.meta.activeTag(value.*)), .{})) {
                        defer ig.endCombo();
                        inline for (info.field_names, info.field_types) |field_name, FieldType| {
                            const selected = std.meta.activeTag(value.*) == @field(info.tag_type.?, field_name);
                            if (ig.selectableEx(comptime title(field_name), selected, .{}, .{ .x = 0, .y = 0 }) and !selected) {
                                value.* = @unionInit(T, field_name, defaultValue(FieldType));
                                changed = true;
                            }
                        }
                    }
                    switch (value.*) {
                        inline else => |*payload, tag| {
                            const Payload = @TypeOf(payload.*);
                            if (Payload != void) {
                                ig.indent();
                                defer ig.unindent();
                                // A payload that is one value is labelled by its variant; one with
                                // fields shows them.
                                const payload_label: ?[:0]const u8 = if (comptime oneWidget(Payload)) comptime title(@tagName(tag)) else null;
                                changed = self.field(Payload, payload_label, payload) or changed;
                            }
                        },
                    }
                    return changed;
                },
                .@"struct" => |info| {
                    if (!beginGroup(label)) return false;
                    defer endGroup(label);
                    var changed = false;
                    inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                        if (attrs.@"comptime") continue;
                        changed = self.field(FieldType, comptime title(field_name), &@field(value, field_name)) or changed;
                    }
                    return changed;
                },
                .array => |info| {
                    if (!beginGroup(label)) return false;
                    defer endGroup(label);
                    var changed = false;
                    for (value, 0..) |*element, index| {
                        var text: [24]u8 = undefined;
                        const element_label = std.fmt.bufPrintSentinel(&text, "{d}", .{index}, 0) catch unreachable;
                        changed = self.field(info.child, element_label, element) or changed;
                    }
                    return changed;
                },
                .pointer => @compileError(@typeName(T) ++ ": a pointer is an address and has no editable representation"),
                else => {
                    row(label orelse "Value");
                    ig.textDisabled("%s (no widget)", @typeName(T).ptr);
                    return false;
                },
            }
        }

        /// The one widget of a row type, in the cell `row` left the cursor in.
        fn widget(self: Self, comptime T: type, value: *T) bool {
            switch (comptime special(T)) {
                .text => return editText(T, value),
                .uuid => return editUuid(T, value),
                .color => return editColor(value),
                .vector => return axes(comptime vectorLength(T).?, @ptrCast(value), 0, 0.01),
                .none => {},
            }
            switch (@typeInfo(T)) {
                .bool => return ig.checkbox("##value", value),
                .float => {
                    if (T != f32) @compileError("only f32 floats have a widget, not " ++ @typeName(T));
                    return ig.dragFloatEx("##value", value, 0.01, 0, 0, "%.3f", .{});
                },
                .int => return ig.inputScalar("##value", dataType(T), value),
                .@"enum" => return editEnum(T, value),
                .optional => |info| {
                    // A value behind a checkbox, on one line.
                    var present = value.* != null;
                    var changed = false;
                    if (ig.checkbox("##present", &present)) {
                        value.* = if (present) defaultValue(info.child) else null;
                        changed = true;
                    }
                    if (value.*) |*inner| {
                        ig.sameLine();
                        ig.setNextItemWidth(fill_width);
                        changed = self.widget(info.child, inner) or changed;
                    }
                    return changed;
                },
                else => comptime unreachable,
            }
        }
    };
}

/// The inspector with no app widgets: built-in panels and reflection.
pub const plain: Inspector(void) = .{ .overrides = {} };

/// `plain.editFields`.
pub fn editFields(comptime T: type, value: *T) bool {
    return plain.editFields(T, value);
}

/// `plain.edit`: a field of a table `editFields` opened.
pub fn edit(comptime T: type, label: [:0]const u8, value: *T) bool {
    return plain.edit(T, label, value);
}

/// ImGui's width for "to the right edge": any negative width leaves that much room, and the smallest
/// leaves none.
pub const fill_width = -std.math.floatMin(f32);

/// Start a field that is one widget: its label in the left column, the cursor in the right with the
/// next widget's width set to fill it. The widget's own label should be hidden (`"##value"`).
pub fn row(label: [:0]const u8) void {
    ig.tableNextRow();
    _ = ig.tableNextColumn();
    ig.alignTextToFramePadding();
    ig.textUnformatted(label);
    _ = ig.tableNextColumn();
    ig.setNextItemWidth(fill_width);
}

/// Start a field that is several rows: a row that opens, labelled `label`, with what follows indented
/// under it until `endGroup`. Returns whether it is open; call `endGroup` only then. A `null` label is
/// the whole of what is edited, not a field of it: no row, always open.
pub fn beginGroup(label: ?[:0]const u8) bool {
    const text = label orelse return true;
    ig.tableNextRow();
    _ = ig.tableNextColumn();
    return ig.treeNodeEx(text, .{ .default_open = true, .span_all_columns = true });
}

pub fn endGroup(label: ?[:0]const u8) void {
    if (label != null) ig.treePop();
}

fn beginTable() bool {
    if (!ig.beginTable("##fields", 2, .{})) return false;
    ig.tableSetupColumnEx("Field", .{ .width_stretch = true }, 0.4, 0);
    ig.tableSetupColumnEx("Value", .{ .width_stretch = true }, 0.6, 0);
    return true;
}

/// `field_name` as a label: the first letter capitalised, underscores as spaces —
/// `gravity_scale` reads "Gravity scale".
pub fn title(comptime field_name: []const u8) [:0]const u8 {
    comptime {
        var text: [field_name.len:0]u8 = undefined;
        for (field_name, 0..) |char, index| text[index] = if (char == '_') ' ' else char;
        if (text.len > 0) text[0] = std.ascii.toUpper(text[0]);
        const final = text;
        return &final;
    }
}

fn titleOfTag(tag: anytype) [*:0]const u8 {
    switch (tag) {
        inline else => |known| return comptime title(@tagName(known)).ptr,
    }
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

/// Make `target` what an edit made of another value: every leaf of `after` that differs from
/// `before` is copied, and nothing else. How one edit applies to every selected entity — move one
/// along X, and each moves to that X while keeping its own Y, as in Unity — rather than making them
/// all copies of the one edited.
///
/// A leaf is a scalar, an enum, a string, a uuid or a bounded list — a vector or a colour is walked,
/// so one axis or one channel carries alone. A union whose variant changed, or whose variant the
/// target does not have, is copied whole; so is an optional turned on or off. Values compare by
/// `scene.eql`, so an unchanged name with a different undefined tail is no change.
pub fn copyChanged(comptime T: type, before: *const T, after: *const T, target: *T) void {
    if (comptime isLeaf(T)) {
        if (!engine.scene.eql(T, before.*, after.*)) target.* = after.*;
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |info| inline for (info.field_names, info.field_attrs) |field_name, attrs| {
            if (attrs.@"comptime") continue;
            copyChanged(@FieldType(T, field_name), &@field(before, field_name), &@field(after, field_name), &@field(target, field_name));
        },
        .@"union" => {
            if (engine.scene.eql(T, before.*, after.*)) return;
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
            } else if (!engine.scene.eql(T, before.*, after.*)) target.* = after.*;
        },
        .array => |info| for (before, after, target) |*b, *a, *t| copyChanged(info.child, b, a, t),
        else => comptime unreachable,
    }
}

/// Copied whole by `copyChanged`: no fields worth carrying one at a time.
fn isLeaf(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => special(T) == .text or special(T) == .uuid or isBoundedArray(T) or std.meta.hasFn(T, "jsonStringify"),
        .@"union", .optional, .array => false,
        else => true,
    };
}

// ---- The engine's components ----

/// Position as coloured X/Y/Z, the angle in degrees, scale as X/Y — where reflection would show
/// radians and three anonymous floats. Each axis button puts that axis back: 0 for position, 1 for
/// scale.
fn editTransform(label: ?[:0]const u8, transform: *Transform) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    var changed = false;
    row("Position");
    ig.pushID("position");
    changed = axes(3, @ptrCast(&transform.position), 0, 0.01) or changed;
    ig.popID();
    row("Rotation");
    changed = editDegrees("##rotation", &transform.rotation) or changed;
    row("Scale");
    ig.pushID("scale");
    changed = axes(2, @ptrCast(&transform.scale), 1, 0.01) or changed;
    ig.popID();
    return changed;
}

/// An angle stored in radians, shown and dragged in degrees. Written back only when dragged, so a
/// value is never rounded by being looked at.
fn editDegrees(id: [:0]const u8, radians: *f32) bool {
    var degrees = std.math.radiansToDegrees(radians.*);
    if (!ig.dragFloatEx(id, &degrees, 0.5, 0, 0, "%.1f°", .{})) return false;
    radians.* = std.math.degreesToRadians(degrees);
    return true;
}

/// The body's kind and shape up front, its material and filtering under a collapsed "Advanced".
fn editBody(label: ?[:0]const u8, body: *BodyDesc) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    var changed = false;
    row("Kind");
    changed = editEnum(@TypeOf(body.kind), &body.kind) or changed;

    row("Shape");
    const collider = &body.collider;
    if (ig.beginCombo("##shape", titleOfTag(std.meta.activeTag(collider.shape)), .{})) {
        defer ig.endCombo();
        // Switching keeps the size: a circle becomes the box around it, a box the circle reaching its
        // longer side — not a zero-sized shape the user then has to find.
        if (ig.selectableEx("Circle", collider.shape == .circle, .{}, .{ .x = 0, .y = 0 }) and collider.shape != .circle) {
            const half = collider.shape.box.half_extents;
            collider.shape = .{ .circle = .{ .radius = @max(half.x, half.y) } };
            changed = true;
        }
        if (ig.selectableEx("Box", collider.shape == .box, .{}, .{ .x = 0, .y = 0 }) and collider.shape != .box) {
            const radius = collider.shape.circle.radius;
            collider.shape = .{ .box = .{ .half_extents = .{ .x = radius, .y = radius } } };
            changed = true;
        }
    }
    switch (collider.shape) {
        .circle => |*circle| {
            row("Radius");
            changed = ig.dragFloatEx("##radius", &circle.radius, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        },
        .box => |*box| {
            row("Half extents");
            ig.pushID("half_extents");
            changed = axes(2, @ptrCast(&box.half_extents), 0.5, 0.01) or changed;
            ig.popID();
        },
    }
    row("Offset");
    ig.pushID("offset");
    changed = axes(2, @ptrCast(&collider.offset), 0, 0.01) or changed;
    ig.popID();
    row("Sensor");
    changed = ig.checkbox("##sensor", &body.sensor) or changed;
    row("One way");
    changed = ig.checkbox("##one_way", &body.one_way) or changed;

    ig.tableNextRow();
    _ = ig.tableNextColumn();
    if (ig.treeNodeEx("Advanced", .{ .span_all_columns = true })) {
        defer ig.treePop();
        inline for (.{ "density", "friction", "restitution" }) |name| {
            row(comptime title(name));
            changed = ig.dragFloatEx("##" ++ name, &@field(collider, name), 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        }
        inline for (.{ "gravity_scale", "linear_damping" }) |name| {
            row(comptime title(name));
            changed = ig.dragFloatEx("##" ++ name, &@field(body, name), 0.01, 0, 0, "%.3f", .{}) or changed;
        }
        row("Layer");
        changed = editBits("##layer", &body.layer) or changed;
        row("Mask");
        changed = editBits("##mask", &body.mask) or changed;
    }
    return changed;
}

/// A bit set — a physics layer or mask — as hex, where its bits can be read off; as a decimal a mask
/// of everything is 4294967295.
pub fn editBits(id: [:0]const u8, value: *u32) bool {
    return ig.inputScalarEx(id, .u32, value, null, null, "%08X", .{ .chars_hexadecimal = true });
}

// ---- Widgets by type ----

const axis_names = [_][:0]const u8{ "X", "Y", "Z", "W" };
/// Red, green and blue for X, Y and Z, as every 3D tool colours its axes — so a field's axis is read
/// off its colour, as a gizmo's handle is. W, which has no convention, is gray.
const axis_colours = [_]ig.Vec4{
    .{ .x = 0.72, .y = 0.20, .z = 0.20, .w = 1 },
    .{ .x = 0.26, .y = 0.56, .z = 0.26, .w = 1 },
    .{ .x = 0.22, .y = 0.38, .z = 0.75, .w = 1 },
    .{ .x = 0.40, .y = 0.40, .z = 0.40, .w = 1 },
};

/// `n` floats side by side, each behind a button in its axis's colour that sets it to `reset`.
fn axes(comptime n: comptime_int, values: *[n]f32, reset: f32, speed: f32) bool {
    const spacing = ig.getStyle().?.item_inner_spacing.x;
    const button = ig.getFrameHeight();
    const available = ig.getContentRegionAvail().x;
    const width = @max(1, (available - n * button - (n - 1) * spacing) / n);
    var changed = false;
    inline for (0..n) |axis| {
        ig.pushIDInt(axis);
        defer ig.popID();
        if (axis > 0) ig.sameLineEx(0, spacing);
        const colour = axis_colours[axis];
        ig.pushStyleColorImVec4(.button, colour);
        ig.pushStyleColorImVec4(.button_hovered, lighter(colour, 0.12));
        ig.pushStyleColorImVec4(.button_active, lighter(colour, 0.24));
        if (ig.buttonEx(axis_names[axis], .{ .x = button, .y = button })) {
            values[axis] = reset;
            changed = true;
        }
        ig.popStyleColorEx(3);
        ig.sameLineEx(0, 0);
        ig.setNextItemWidth(width);
        changed = ig.dragFloatEx("##axis", &values[axis], speed, 0, 0, "%.3f", .{}) or changed;
    }
    return changed;
}

fn lighter(colour: ig.Vec4, amount: f32) ig.Vec4 {
    return .{ .x = @min(1, colour.x + amount), .y = @min(1, colour.y + amount), .z = @min(1, colour.z + amount), .w = colour.w };
}

/// R, G, B and A, with an alpha bar in the picker and a checkerboard behind the half that shows it.
fn editColor(value: *math.Color) bool {
    return ig.colorEdit4("##colour", @ptrCast(value), .{ .alpha_bar = true, .alpha_preview_half = true });
}

fn editEnum(comptime T: type, value: *T) bool {
    var changed = false;
    if (ig.beginCombo("##value", titleOfTag(value.*), .{})) {
        defer ig.endCombo();
        inline for (@typeInfo(T).@"enum".field_names) |field_name| {
            const selected = value.* == @field(T, field_name);
            if (ig.selectableEx(comptime title(field_name), selected, .{}, .{ .x = 0, .y = 0 })) {
                changed = changed or !selected;
                value.* = @field(T, field_name);
            }
        }
    }
    return changed;
}

fn editText(comptime T: type, value: *T) bool {
    var buffer: [T.capacity + 1]u8 = undefined;
    const current = value.text();
    @memcpy(buffer[0..current.len], current);
    buffer[current.len] = 0;
    if (!ig.inputText("##value", &buffer[0], buffer.len, .{})) return false;
    // Cannot overflow: the buffer holds at most `capacity` bytes plus the terminator.
    value.set(std.mem.sliceTo(&buffer, 0)) catch unreachable;
    return true;
}

/// A uuid as its text, committed only when what is typed parses — a half-typed uuid is not a value.
fn editUuid(comptime T: type, value: *T) bool {
    var buffer: [37]u8 = undefined;
    _ = std.fmt.bufPrintSentinel(&buffer, "{f}", .{value.*}, 0) catch unreachable;
    if (!ig.inputText("##value", &buffer[0], buffer.len, .{ .chars_no_blank = true })) return false;
    const parsed = T.parse(std.mem.sliceTo(&buffer, 0)) catch return false;
    if (parsed.eql(value.*)) return false;
    value.* = parsed;
    return true;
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

fn isBoundedArray(comptime T: type) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "capacity") or !@hasDecl(T, "Element")) return false;
    return T == utils.BoundedArray(T.Element, T.capacity);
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
    // The `[*]f32` cast in `axes` is only sound if the fields sit back to back.
    try std.testing.expectEqual(@as(usize, 12), @offsetOf(math.Vec4f, "w"));
    try std.testing.expectEqual(@as(usize, 4), @offsetOf(math.Vec2f, "y"));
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
    try std.testing.expect(comptime isBoundedArray(utils.BoundedArray(u8, 8)));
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

test "a field name reads as a label" {
    try std.testing.expectEqualStrings("Gravity scale", comptime title("gravity_scale"));
    try std.testing.expectEqualStrings("X", comptime title("x"));
}

test "an edit carries to another value only the leaf it changed" {
    const Thing = struct { transform: Transform, name: engine.scene.Name, shape: engine.physics.Shape, flag: ?math.Vec2f };
    const before = Thing{
        .transform = .{ .position = .{ .x = 1, .y = 2, .z = 3 } },
        .name = try .fromText("one"),
        .shape = .{ .box = .{ .half_extents = .{ .x = 1, .y = 1 } } },
        .flag = .{ .x = 0, .y = 0 },
    };
    // Y moved, the box widened, the optional's X changed.
    var after = before;
    after.transform.position.y = 5;
    after.shape.box.half_extents.x = 4;
    after.flag.?.x = 9;

    var target = Thing{
        .transform = .{ .position = .{ .x = 7, .y = 8, .z = 9 }, .rotation = 2 },
        .name = try .fromText("two"),
        .shape = .{ .box = .{ .half_extents = .{ .x = 2, .y = 3 } } },
        .flag = .{ .x = 6, .y = 6 },
    };
    copyChanged(Thing, &before, &after, &target);
    try std.testing.expectEqual(math.Vec3f{ .x = 7, .y = 5, .z = 9 }, target.transform.position);
    try std.testing.expectEqual(@as(f32, 2), target.transform.rotation);
    try std.testing.expectEqualStrings("two", target.name.text());
    try std.testing.expectEqual(math.Vec2f{ .x = 4, .y = 3 }, target.shape.box.half_extents);
    try std.testing.expectEqual(math.Vec2f{ .x = 9, .y = 6 }, target.flag.?);
}

test "a union switched to another variant, or edited in one the target lacks, is copied whole" {
    const Shape = engine.physics.Shape;
    const box: Shape = .{ .box = .{ .half_extents = .{ .x = 1, .y = 1 } } };
    var target: Shape = .{ .circle = .{ .radius = 3 } };
    var widened = box;
    widened.box.half_extents.x = 2;
    copyChanged(Shape, &box, &widened, &target);
    try std.testing.expectEqual(widened, target);

    const circle: Shape = .{ .circle = .{ .radius = 0.5 } };
    target = .{ .box = .{ .half_extents = .{ .x = 7, .y = 7 } } };
    copyChanged(Shape, &box, &circle, &target);
    try std.testing.expectEqual(circle, target);
}

/// Runs `draw` inside one window of a headless ImGui frame — no device, no font upload: with
/// `renderer_has_textures` set, ImGui builds its font atlas lazily and asks for textures in the draw
/// data, which nothing here reads.
fn testFrame(draw: anytype, args: anytype) !void {
    const context = ig.createContext(null) orelse return error.ImGuiContextCreationFailed;
    defer ig.destroyContext(context);
    const io = ig.getIO().?;
    io.ini_filename = null;
    io.display_size = .{ .x = 800, .y = 600 };
    io.delta_time = 1.0 / 60.0;
    io.backend_flags.renderer_has_textures = true;
    ig.newFrame();
    _ = ig.begin("test", null, .{});
    @call(.auto, draw, args);
    ig.end();
    ig.render();
}

test "an app's widget is used wherever its type is, not only at the top" {
    const Overrides = struct {
        sprite_refs: usize = 0,
        pub fn handles(comptime T: type) bool {
            return T == engine.SpriteRef;
        }
        pub fn edit(self: *@This(), comptime T: type, label: ?[:0]const u8, value: *T) bool {
            _ = label;
            _ = value;
            self.sprite_refs += 1;
            return false;
        }
    };
    // A game's component holding a sprite two levels down, and the engine's `Sprite` holding one.
    const Pickup = struct { icon: struct { sprite: engine.SpriteRef, scale: f32 = 1 }, sound: ?u32 = null };
    var overrides: Overrides = .{};
    var pickup = defaultValue(Pickup);
    var sprite = defaultValue(engine.Sprite);
    var ref = defaultValue(engine.SpriteRef);
    const inspector: Inspector(Overrides) = .{ .overrides = &overrides };
    try testFrame(struct {
        fn draw(i: Inspector(Overrides), p: *Pickup, s: *engine.Sprite, r: *engine.SpriteRef) void {
            _ = i.editFields(Pickup, p);
            _ = i.editFields(engine.Sprite, s);
            _ = i.editFields(engine.SpriteRef, r);
        }
    }.draw, .{ inspector, &pickup, &sprite, &ref });
    try std.testing.expectEqual(@as(usize, 3), overrides.sprite_refs);
}

test "the built-in panels and reflection draw every engine component without an override" {
    // Nothing to assert beyond running: every widget path, through a frame, under ImGui's own checks
    // (an unbalanced ID or tree push asserts in `end`).
    const Everything = struct {
        transform: Transform,
        body: BodyDesc,
        sprite: engine.Sprite,
        tilemap: engine.Tilemap,
        name: engine.scene.Name,
        list: [2]?math.Vec2f,
        choice: union(enum) { none, value: f32, nested: struct { flag: bool } },
    };
    var value = defaultValue(Everything);
    value.body.collider = .{ .shape = .{ .box = .{ .half_extents = .{ .x = 1, .y = 1 } } } };
    try testFrame(struct {
        fn draw(v: *Everything) void {
            _ = editFields(Everything, v);
            _ = editFields(engine.scene.Name, &v.name);
        }
    }.draw, .{&value});
}
