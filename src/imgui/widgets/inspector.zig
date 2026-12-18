//! Edit any plain-data value with ImGui widgets chosen by its type: the app's own widgets where it
//! has some, panels of the engine's for the engine's components, reflection for the rest.
//!
//! The reflection is the same type walk the entity serializer does (`engine.scene.storage`), aimed at
//! widgets instead of JSON — so whatever an app can put in an authored entity, a tool can edit
//! without the app writing UI for it. The two agree on the vocabulary: `BoundedString` and `Uuid` are
//! recognized by type identity, unions must be tagged (an untagged one is a compile error), pointers
//! are a compile error, and a float must be `f32`.
//!
//! **A type's widget comes from its type alone** — a `math.Color` gets an RGBA picker because it is a
//! `Color`, a `math.Transform2D` its position, angle in degrees and scale because it is a
//! `Transform2D`, a `physics_parts.Layers` hex because it is `Layers` — never from what a field is called.
//! `math.Vec2f`/`Vec3f`/`Vec4f` are drag fields, one per axis, each behind an X/Y/Z/W button that
//! puts it back to zero. A field has no range, tooltip or visibility of its own; an app that wants one
//! draws that field itself (`Inspector`, `editOtherFields`).
//!
//! **Fields are rows of a two-column table, the label left and the widget filling the right.** A
//! struct within a struct is a row that opens, its fields indented under it. Labels are field names
//! read as words (`title`).

const std = @import("std");
const math = @import("math");
const utils = @import("utils");
const engine = @import("egg-9");
const ig = @import("dear_imgui");
const c_string = @import("c_string.zig");

const BodyDesc = engine.physics2d.BodyDesc;

/// An inspector whose widgets for some types are the app's own — a sprite picker that knows the
/// game's atlases.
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
/// `Sprite`, inside an app's own component — not only where a component *is* one.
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
            if (comptime isOneWidget(T)) {
                // One widget — a name, a color — needs no label beside the header that names it.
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

        /// The fields of `value` not named in `skip`, as rows of the table `editFields` opened — for an
        /// override that draws some of a value's fields itself and hands the rest back to reflection,
        /// rather than drawing every field by hand to add one row.
        pub fn editOtherFields(self: Self, comptime T: type, value: *T, comptime skip: []const []const u8) bool {
            const info = @typeInfo(T).@"struct";
            var changed = false;
            inline for (info.field_names, info.field_types, info.field_attrs) |field_name, FieldType, attrs| {
                if (attrs.@"comptime") continue;
                if (comptime isNamed(skip, field_name)) continue;
                changed = self.field(FieldType, comptime title(field_name), &@field(value, field_name)) or changed;
            }
            return changed;
        }

        fn isOverridden(comptime T: type) bool {
            return Overrides != void and Overrides.handles(T);
        }

        /// Drawn as one widget in one row, as opposed to fields of its own. Never an overridden type,
        /// nor an optional of one: the app's widget draws its own rows, so it cannot sit after a
        /// checkbox on one line.
        fn isOneWidget(comptime T: type) bool {
            if (isOverridden(T)) return false;
            if (classify(T) != .none) return true;
            return switch (@typeInfo(T)) {
                .bool, .float, .int, .@"enum" => true,
                .optional => |info| isOneWidget(info.child),
                else => false,
            };
        }

        fn field(self: Self, comptime T: type, label: ?[:0]const u8, value: *T) bool {
            if (label) |text| ig.pushID(text);
            defer if (label != null) ig.popID();

            if (comptime isOverridden(T)) return self.overrides.edit(T, label, value);
            if (T == math.Transform2D) return editTransform(label, value);
            if (T == math.Transform3D) return editTransform3D(label, value);
            if (T == BodyDesc) return editBody(label, value, .{});
            if (T == engine.scene.GameComponents) return editGameComponents(label, value);
            if (comptime isOneWidget(T)) {
                row(label orelse "Value");
                return self.widget(T, value);
            }
            // Its live items, each edited in place and removable, and one more added — its default
            // (`makeDefault`) — while there is room.
            if (comptime utils.isBoundedArray(T)) {
                if (!beginGroup(label)) return false;
                defer endGroup(label);
                var changed = false;
                var index: usize = 0;
                while (index < value.len) {
                    var text: [24]u8 = undefined;
                    const element_label = std.fmt.bufPrintSentinel(&text, "{d}", .{index}, 0) catch unreachable;
                    changed = self.field(T.Element, element_label, &value.slice()[index]) or changed;
                    row("");
                    ig.pushIDInt(@intCast(index));
                    defer ig.popID();
                    if (ig.smallButton("Remove")) {
                        _ = value.orderedRemove(index);
                        changed = true;
                        continue;
                    }
                    index += 1;
                }
                row("");
                ig.beginDisabled(value.len >= T.capacity);
                defer ig.endDisabled();
                if (ig.smallButton("Add")) {
                    value.append(engine.scene.storage.makeDefault(T.Element)) catch unreachable;
                    changed = true;
                }
                return changed;
            }

            switch (@typeInfo(T)) {
                .optional => |info| {
                    // A composite behind a checkbox: the checkbox is the row, the value's fields sit
                    // indented under it while it is ticked.
                    row(label orelse "Value");
                    var present = value.* != null;
                    var changed = false;
                    if (ig.checkbox("##present", &present)) {
                        value.* = if (present) engine.scene.storage.makeDefault(info.child) else null;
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
                                value.* = @unionInit(T, field_name, engine.scene.storage.makeDefault(FieldType));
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
                                // A payload that is one value is labeled by its variant; one with
                                // fields shows them.
                                const payload_label: ?[:0]const u8 = if (comptime isOneWidget(Payload)) comptime title(@tagName(tag)) else null;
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
            switch (comptime classify(T)) {
                .text => return editText(T, value),
                .uuid => return editUuid(T, value),
                .color => return editColor(value),
                .layers => return editLayers("##value", value),
                .rotation => return editRotation(value),
                .vector => return editAxes(comptime vectorLength(T).?, @ptrCast(value), 0, 0.01),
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
                        value.* = if (present) engine.scene.storage.makeDefault(info.child) else null;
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

/// `plain.editOtherFields`.
pub fn editOtherFields(comptime T: type, value: *T, comptime skip: []const []const u8) bool {
    return plain.editOtherFields(T, value, skip);
}

fn isNamed(comptime names: []const []const u8, comptime name: []const u8) bool {
    for (names) |candidate| if (std.mem.eql(u8, candidate, name)) return true;
    return false;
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

/// Start a field that is several rows: a row that opens, labeled `label`, with what follows indented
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

/// Open the two-column table of fields that `row`, `beginGroup` and `edit` draw into, for an app drawing
/// fields it knows only at run time; `ig.endTable()` after, when it returns true. `editFields` opens
/// its own.
pub fn beginTable() bool {
    if (!ig.beginTable("##fields", 2, .{})) return false;
    ig.tableSetupColumnEx("Field", .{ .width_stretch = true }, 0.4, 0);
    ig.tableSetupColumnEx("Value", .{ .width_stretch = true }, 0.6, 0);
    return true;
}

/// `field_name` as a label: the first letter capitalized, underscores as spaces —
/// `gravity_scale` reads "Gravity scale".
pub fn title(comptime field_name: []const u8) [:0]const u8 {
    comptime {
        // A loop over the name, inside whatever comptime evaluation asks — a walk over every component
        // shares one budget — so room for this name's characters is made here.
        @setEvalBranchQuota(1000 + 2 * field_name.len);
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

// ---- The engine's components ----

/// Position as colored X/Y/Z, the angle in degrees, scale as X/Y — where reflection would show
/// radians and three anonymous floats. Each axis button puts that axis back: 0 for position, 1 for
/// scale.
fn editTransform(label: ?[:0]const u8, transform: *math.Transform2D) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    var changed = false;
    row("Position");
    ig.pushID("position");
    changed = editAxes(3, @ptrCast(&transform.position), 0, 0.01) or changed;
    ig.popID();
    row("Rotation");
    changed = editDegrees("##rotation", &transform.rotation) or changed;
    row("Scale");
    ig.pushID("scale");
    changed = editAxes(2, @ptrCast(&transform.scale), 1, 0.01) or changed;
    ig.popID();
    return changed;
}

/// Position as colored X/Y/Z, the rotation as Euler angles in degrees — yaw, pitch and roll, the
/// order `math.Quat.fromEuler` turns in, each about its own axis — and scale as X/Y/Z, where reflection
/// would show a quaternion's four numbers. Each axis button puts that axis back: 0 for position and
/// rotation, 1 for scale.
fn editTransform3D(label: ?[:0]const u8, transform: *math.Transform3D) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    var changed = false;
    row("Position");
    ig.pushID("position");
    changed = editAxes(3, @ptrCast(&transform.position), 0, 0.01) or changed;
    ig.popID();
    row("Rotation");
    ig.pushID("rotation");
    changed = editRotation(&transform.rotation) or changed;
    ig.popID();
    row("Scale");
    ig.pushID("scale");
    changed = editAxes(3, @ptrCast(&transform.scale), 1, 0.01) or changed;
    ig.popID();
    return changed;
}

/// A 3D rotation as Euler angles in degrees — yaw, pitch and roll, each about its own axis in
/// `math.Quat.fromEuler`'s order — the angles typed kept while they make it (`KeptAngles`), in the cell
/// the cursor is in, under the current id.
fn editRotation(rotation: *math.Quat) bool {
    const kept: KeptAngles = .init();
    const storage = ig.getStateStorage().?;
    var degrees = kept.shown(storage, rotation.*);
    if (!editAxes(3, &degrees, 0, 0.5)) return false;
    rotation.* = kept.keep(storage, degrees);
    return true;
}

/// The Euler angles a rotation is being edited in, kept in ImGui's state storage with the rotation they
/// made, under the widget's id. Shown while the rotation is still that one, so 190° stays 190° rather
/// than reading back as −170°, and a yaw past straight up keeps its pitch; any other rotation — an
/// undo, the gizmo, another entity — shows its own angles (`math.Quat.toEuler`).
const KeptAngles = struct {
    /// The three angles in degrees, then the rotation's x, y, z and w.
    ids: [7]ig.ID,

    fn init() KeptAngles {
        var ids: [7]ig.ID = undefined;
        for (&ids, 0..) |*id, index| id.* = ig.getIDInt(@intCast(index));
        return .{ .ids = ids };
    }

    /// The angles to show for `rotation`, in degrees: the kept ones while it is the one they made.
    fn shown(self: KeptAngles, storage: *ig.Storage, rotation: math.Quat) [3]f32 {
        const made = [4]f32{ rotation.x, rotation.y, rotation.z, rotation.w };
        for (made, self.ids[3..]) |component, id| {
            // NaN is never equal: an empty storage keeps nothing.
            if (storage.getFloat(id, std.math.nan(f32)) != component) {
                const radians = rotation.toEuler();
                // Plus zero turns a negative zero — `asin` of one — into zero, so no turn reads 0, not −0.
                return .{ std.math.radiansToDegrees(radians.x) + 0, std.math.radiansToDegrees(radians.y) + 0, std.math.radiansToDegrees(radians.z) + 0 };
            }
        }
        var degrees: [3]f32 = undefined;
        for (&degrees, self.ids[0..3]) |*angle, id| angle.* = storage.getFloat(id, 0);
        return degrees;
    }

    /// The rotation `degrees` make, kept with them.
    fn keep(self: KeptAngles, storage: *ig.Storage, degrees: [3]f32) math.Quat {
        const rotation = math.Quat.fromEuler(.{
            .x = std.math.degreesToRadians(degrees[0]),
            .y = std.math.degreesToRadians(degrees[1]),
            .z = std.math.degreesToRadians(degrees[2]),
        }).normalize();
        for (degrees, self.ids[0..3]) |angle, id| storage.setFloat(id, angle);
        for ([4]f32{ rotation.x, rotation.y, rotation.z, rotation.w }, self.ids[3..]) |component, id| storage.setFloat(id, component);
        return rotation;
    }
};

/// An angle stored in radians, shown and dragged in degrees. Written back only when dragged, so a
/// value is never rounded by being looked at.
fn editDegrees(id: [:0]const u8, radians: *f32) bool {
    var degrees = std.math.radiansToDegrees(radians.*);
    if (!ig.dragFloatEx(id, &degrees, 0.5, 0, 0, "%.1f°", .{})) return false;
    radians.* = std.math.degreesToRadians(degrees);
    return true;
}

/// How `editBody` draws a body.
pub const BodyOptions = struct {
    /// The collider's shape, size and offset shown but not edited — set elsewhere — while its kind,
    /// filtering and material stay editable.
    collider_read_only: bool = false,
};

/// The panel a `physics2d.BodyDesc` is drawn with: its kind, shape, bounciness and friction up front,
/// its density, motion and filtering under a collapsed "Advanced". What an override drawing a body calls, with rows of its own
/// around it; `label` as `Inspector.edit`'s. Whether anything changed.
pub fn editBody(label: ?[:0]const u8, body: *BodyDesc, options: BodyOptions) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    var changed = false;
    row("Kind");
    changed = editEnum(@TypeOf(body.kind), &body.kind) or changed;

    ig.beginDisabled(options.collider_read_only);
    row("Shape");
    const collider = &body.collider;
    if (ig.beginCombo("##shape", titleOfTag(std.meta.activeTag(collider.shape)), .{})) {
        defer ig.endCombo();
        // Switching keeps the size: a circle becomes the box around it, a box the circle reaching its
        // longer side, a box a polygon of its corners and a circle a hexagon in it — not a zero-sized
        // shape the user then has to find.
        const size = shapeSize(collider.shape);
        if (ig.selectableEx("Circle", collider.shape == .circle, .{}, .{ .x = 0, .y = 0 }) and collider.shape != .circle) {
            collider.shape = .{ .circle = .{ .radius = @max(size.x, size.y) / 2 } };
            changed = true;
        }
        if (ig.selectableEx("Box", collider.shape == .box, .{}, .{ .x = 0, .y = 0 }) and collider.shape != .box) {
            collider.shape = .{ .box = .{ .size = size } };
            changed = true;
        }
        if (ig.selectableEx("Polygon", collider.shape == .polygon, .{}, .{ .x = 0, .y = 0 }) and collider.shape != .polygon) {
            collider.shape = .{ .polygon = .{ .points = switch (collider.shape) {
                .circle => |circle| engine.physics2d.regularPolygon(6, circle.radius, 0),
                else => corners: {
                    var points: engine.physics2d.PolygonPoints = .{};
                    const half: math.Vec2f = .{ .x = size.x / 2, .y = size.y / 2 };
                    points.appendSlice(&.{ .{ .x = -half.x, .y = -half.y }, .{ .x = half.x, .y = -half.y }, half, .{ .x = -half.x, .y = half.y } }) catch unreachable;
                    break :corners points;
                },
            } } };
            changed = true;
        }
    }
    switch (collider.shape) {
        .circle => |*circle| {
            row("Radius");
            changed = ig.dragFloatEx("##radius", &circle.radius, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        },
        .box => |*box| {
            row("Size");
            ig.pushID("size");
            changed = editAxes(2, @ptrCast(&box.size), 1, 0.01) or changed;
            ig.popID();
        },
        .polygon => |*polygon| {
            for (polygon.points.slice(), 0..) |*point, index| {
                var label_buffer: [16]u8 = undefined;
                row(std.fmt.bufPrintSentinel(&label_buffer, "Point {d}", .{index + 1}, 0) catch "Point");
                ig.pushIDInt(@intCast(index));
                changed = editAxes(2, @ptrCast(point), 0, 0.01) or changed;
                ig.popID();
            }
            row("");
            // A new point halfway along the closing edge, so the polygon stays what it was until moved.
            if (polygon.points.len < engine.physics2d.max_polygon_points and ig.smallButton("Add point")) {
                const points = polygon.points.constSlice();
                const first = points[0];
                const last = points[points.len - 1];
                polygon.points.append(.{ .x = (first.x + last.x) / 2, .y = (first.y + last.y) / 2 }) catch unreachable;
                changed = true;
            }
            if (polygon.points.len > 3) {
                ig.sameLine();
                if (ig.smallButton("Remove point")) {
                    _ = polygon.points.pop();
                    changed = true;
                }
            }
            if (!collider.isValid()) {
                row("");
                ig.textDisabled("Not convex and counterclockwise: the body won't be made");
            }
        },
    }
    row("Offset");
    ig.pushID("offset");
    changed = editAxes(2, @ptrCast(&collider.offset), 0, 0.01) or changed;
    ig.popID();
    ig.endDisabled();
    row("Sensor");
    changed = ig.checkbox("##sensor", &body.sensor) or changed;
    row("One way");
    changed = ig.checkbox("##one_way", &body.one_way) or changed;
    row("Fixed rotation");
    changed = ig.checkbox("##fixed_rotation", &body.fixed_rotation) or changed;
    // Up front, the material most often tuned. A slider over 0 to 1, where restitution means
    // something physical; Ctrl-click types past 1, which gains energy each bounce.
    row("Restitution");
    changed = ig.sliderFloatEx("##restitution", &collider.restitution, 0, 1, "%.2f", .{}) or changed;
    ig.setItemTooltip("Bounciness: 0 stops dead, 1 bounces back as high as it fell. A pair uses the larger of its two. Ctrl-click to type more than 1, which gains energy each bounce.");
    if (collider.restitution < 0) collider.restitution = 0;
    row("Friction");
    changed = ig.dragFloatEx("##friction", &collider.friction, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
    ig.setItemTooltip("0 slides freely. A pair uses the geometric mean of its two, so ice stays ice.");

    ig.tableNextRow();
    _ = ig.tableNextColumn();
    if (ig.treeNodeEx("Advanced", .{ .span_all_columns = true })) {
        defer ig.treePop();
        row("Density");
        changed = ig.dragFloatEx("##density", &collider.density, 0.01, 0, std.math.floatMax(f32), "%.3f", .{ .clamp_on_input = true }) or changed;
        inline for (.{ "gravity_scale", "linear_damping", "angular_damping" }) |name| {
            row(comptime title(name));
            changed = ig.dragFloatEx("##" ++ name, &@field(body, name), 0.01, 0, 0, "%.3f", .{}) or changed;
        }
        // In degrees a second, as the transform's rotation is shown in degrees; stored in radians.
        row("Angular velocity");
        var degrees = std.math.radiansToDegrees(body.angular_velocity);
        if (ig.dragFloatEx("##angular_velocity", &degrees, 1, 0, 0, "%.1f°/s", .{})) {
            body.angular_velocity = std.math.degreesToRadians(degrees);
            changed = true;
        }
        row("Layer");
        changed = editLayers("##layer", &body.layer) or changed;
        row("Mask");
        changed = editLayers("##mask", &body.mask) or changed;
    }
    return changed;
}

/// Collision layers as hex, where their bits can be read off; as a decimal a mask of everything is
/// 4294967295. Chosen by type (`physics_parts.Layers`), as a color's picker is.
fn editLayers(id: [:0]const u8, value: *engine.physics_parts.Layers) bool {
    return ig.inputScalarEx(id, .u32, &value.bits, null, null, "%08X", .{ .chars_hexadecimal = true });
}

// ---- Widgets by type ----

const axis_names = [_][:0]const u8{ "X", "Y", "Z", "W" };
/// Red, green and blue for X, Y and Z, as every 3D tool colors its axes — so a field's axis is read
/// off its color, as a gizmo's handle is. W, which has no convention, is gray.
const axis_colors = [_]ig.Vec4{
    .{ .x = 0.72, .y = 0.20, .z = 0.20, .w = 1 },
    .{ .x = 0.26, .y = 0.56, .z = 0.26, .w = 1 },
    .{ .x = 0.22, .y = 0.38, .z = 0.75, .w = 1 },
    .{ .x = 0.40, .y = 0.40, .z = 0.40, .w = 1 },
};

/// `n` floats side by side, each behind a button in its axis's color that sets it to `reset`.
/// The width and height of the box around a collider shape, about its center.
fn shapeSize(shape: engine.physics2d.Shape) math.Vec2f {
    return switch (shape) {
        .circle => |circle| .{ .x = 2 * circle.radius, .y = 2 * circle.radius },
        .box => |box| box.size,
        .polygon => |polygon| blk: {
            var reach: math.Vec2f = .{ .x = 0, .y = 0 };
            for (polygon.points.constSlice()) |p| reach = .{ .x = @max(reach.x, @abs(p.x)), .y = @max(reach.y, @abs(p.y)) };
            break :blk .{ .x = 2 * reach.x, .y = 2 * reach.y };
        },
    };
}

fn editAxes(comptime n: comptime_int, values: *[n]f32, reset: f32, speed: f32) bool {
    const spacing = ig.getStyle().?.item_inner_spacing.x;
    const button = ig.getFrameHeight();
    const available = ig.getContentRegionAvail().x;
    const width = @max(1, (available - n * button - (n - 1) * spacing) / n);
    var changed = false;
    inline for (0..n) |axis| {
        ig.pushIDInt(axis);
        defer ig.popID();
        if (axis > 0) ig.sameLineEx(0, spacing);
        const color = axis_colors[axis];
        ig.pushStyleColorImVec4(.button, color);
        ig.pushStyleColorImVec4(.button_hovered, lighter(color, 0.12));
        ig.pushStyleColorImVec4(.button_active, lighter(color, 0.24));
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

fn lighter(color: ig.Vec4, amount: f32) ig.Vec4 {
    return .{ .x = @min(1, color.x + amount), .y = @min(1, color.y + amount), .z = @min(1, color.z + amount), .w = color.w };
}

/// A color as an sRGB color in 0..1, with an alpha bar, and an intensity in stops under it; what is
/// stored is their product, the linear floats a scene file holds (`src/imgui/CLAUDE.md`).
fn editColor(value: *math.Color) bool {
    // The intensity being edited is kept while the color is the one it made, or a darker pick would
    // be read back as less intensity.
    const storage = ig.getStateStorage().?;
    const kept_stops = ig.getID("##kept_stops");
    const kept_peak = ig.getID("##kept_peak");
    var stops = if (storage.getFloat(kept_peak, -1) == peakOf(value.*)) storage.getFloat(kept_stops, 0) else findStops(value.*);

    // The width the caller set is the color's; the intensity, on the line under it, fills the same.
    const width = ig.calcItemWidth();
    var display = toDisplay(value.*, stops);
    var changed = false;
    if (ig.colorEdit4("##color", &display, .{ .alpha_bar = true, .alpha_preview_half = true, .float = true })) {
        value.* = fromDisplay(display, stops);
        changed = true;
    }
    ig.setNextItemWidth(width);
    const before = stops;
    if (ig.dragFloatEx("##stops", &stops, 0.05, 0, max_stops, "%.2f stops", .{ .clamp_on_input = true })) {
        value.* = brighten(value.*, stops - before);
        changed = true;
    }
    ig.setItemTooltip("Intensity: each stop doubles the color, past white for bloom");
    if (changed) {
        storage.setFloat(kept_stops, stops);
        storage.setFloat(kept_peak, peakOf(value.*));
    }
    return changed;
}

/// The most stops a color's intensity is given: 2^16, about the largest half float.
const max_stops = 16;

fn peakOf(color: math.Color) f32 {
    return @max(color.r, color.g, color.b);
}

/// The fewest stops that bring a color's brightest channel to 1 or below.
fn findStops(color: math.Color) f32 {
    const peak = peakOf(color);
    return if (peak > 1) @min(std.math.log2(peak), max_stops) else 0;
}

/// A linear color, divided by its intensity, as the sRGB values a color picker shows.
fn toDisplay(color: math.Color, stops: f32) [4]f32 {
    return brighten(color, -stops).encodeSrgb().toArray();
}

/// A picker's sRGB values, at an intensity, as the linear color they are: `toDisplay`'s inverse.
fn fromDisplay(display: [4]f32, stops: f32) math.Color {
    return brighten(math.Color.decodeSrgb(.{ .r = display[0], .g = display[1], .b = display[2], .a = display[3] }), stops);
}

/// `color` `stops` brighter — doubled per stop, halved per negative one — alpha as it is.
fn brighten(color: math.Color, stops: f32) math.Color {
    const scale = std.math.exp2(stops);
    return .{ .r = color.r * scale, .g = color.g * scale, .b = color.b * scale, .a = color.a };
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
    var buffer: [T.capacity:0]u8 = undefined;
    _ = c_string.terminate(&buffer, value.text());
    if (!ig.inputText("##value", &buffer[0], buffer.len + 1, .{})) return false;
    // Cannot overflow: the buffer holds at most `capacity` bytes plus the terminator.
    value.set(std.mem.sliceTo(&buffer, 0)) catch unreachable;
    return true;
}

/// An entity's game components as their JSON, one row each under its name, a value committed only
/// when what is typed is JSON and fits — what a tool shows of types it does not know. An app that
/// knows them draws its own (`Inspector`).
pub fn editGameComponents(label: ?[:0]const u8, value: *engine.scene.GameComponents) bool {
    if (!beginGroup(label)) return false;
    defer endGroup(label);
    if (value.count() == 0) {
        row("");
        ig.textDisabled("No game components");
        return false;
    }
    var changed = false;
    // Edited from a copy, since a commit rewrites the text the members are read from.
    const before = value.*;
    var members = before.iterator();
    while (members.next()) |member| {
        var name: [64:0]u8 = undefined;
        const name_text = c_string.terminate(&name, member.name);
        ig.pushID(name_text);
        defer ig.popID();
        var compact: [engine.scene.GameComponents.capacity]u8 = undefined;
        const edited = editJson(name_text, member.json, &compact) orelse continue;
        value.put(member.name, edited) catch continue;
        changed = true;
    }
    return changed;
}

/// `json` as its text in the row `label`, of the table `beginTable` or `editFields` opened: what is
/// typed, made compact into `out`, once it parses — a half-typed value is not one yet — else `null`.
/// For a value whose shape is known only as JSON: a game's own component, or a field of one.
pub fn editJson(label: [:0]const u8, json: []const u8, out: *[engine.scene.GameComponents.capacity]u8) ?[]const u8 {
    row(label);
    var buffer: [engine.scene.GameComponents.capacity:0]u8 = undefined;
    _ = c_string.terminate(&buffer, json);
    if (!ig.inputText("##json", &buffer[0], buffer.len + 1, .{})) return null;
    var scratch: [8 * engine.scene.GameComponents.capacity]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&scratch);
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, fixed.allocator(), std.mem.sliceTo(&buffer, 0), .{ .parse_numbers = false }) catch return null;
    var writer: std.Io.Writer = .fixed(out);
    std.json.Stringify.value(parsed, .{}, &writer) catch return null;
    return writer.buffered();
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

/// The types with a widget of their own, recognized by identity before the structural walk — each is
/// a struct, and would otherwise be edited field by field.
const Special = enum { none, text, uuid, color, vector, layers, rotation };

fn classify(comptime T: type) Special {
    if (utils.isBoundedString(T)) return .text;
    if (utils.isUuid(T)) return .uuid;
    if (T == math.Color) return .color;
    if (T == engine.physics_parts.Layers) return .layers;
    if (T == math.Quat) return .rotation;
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

test "vectors are recognized by type, and their components are consecutive" {
    try std.testing.expectEqual(@as(?comptime_int, 3), comptime vectorLength(math.Vec3f));
    try std.testing.expectEqual(@as(?comptime_int, null), comptime vectorLength(struct { x: f32, y: f32 }));
    // The `[*]f32` cast in `editAxes` is only sound if the fields sit back to back.
    try std.testing.expectEqual(@as(usize, 12), @offsetOf(math.Vec4f, "w"));
    try std.testing.expectEqual(@as(usize, 4), @offsetOf(math.Vec2f, "y"));
}

test "a color is a `Color`, not a four-vector with a color's name" {
    // A `Vec4f` stays a vector whatever its field is called, and a struct shaped like a color is not
    // one.
    try std.testing.expectEqual(Special.color, comptime classify(math.Color));
    try std.testing.expectEqual(Special.vector, comptime classify(math.Vec4f));
    try std.testing.expectEqual(Special.none, comptime classify(struct { r: f32, g: f32, b: f32, a: f32 }));
    // A turn is a rotation wherever it is — a collider's turn as an entity's — not four numbers.
    try std.testing.expectEqual(Special.rotation, comptime classify(math.Quat));
}

test "a color brighter than white splits into a picker's color and the stops that bring it there" {
    // (4, 2, 1) is two stops above (1, 0.5, 0.25): its brightest channel shows as white, the rest as
    // their sRGB encodes (0.5 encodes as 188 of 255), and alpha untouched.
    const bright: math.Color = .{ .r = 4, .g = 2, .b = 1, .a = 0.75 };
    try std.testing.expectApproxEqAbs(@as(f32, 2), findStops(bright), 1e-6);
    const display = toDisplay(bright, findStops(bright));
    try std.testing.expectApproxEqAbs(@as(f32, 1), display[0], 1e-6);
    try std.testing.expectEqual(@as(f32, 188), @round(display[1] * 255));
    try std.testing.expectEqual(@as(f32, 0.75), display[3]);
    // And joined back, the same linear floats.
    const back = fromDisplay(display, findStops(bright));
    inline for (.{ "r", "g", "b", "a" }) |channel| try std.testing.expectApproxEqAbs(@field(bright, channel), @field(back, channel), 1e-4);
}

test "a color within white has no intensity, and is shown as its own sRGB encode" {
    // Stops of 0 for anything up to 1, so an ordinary color is never divided; and the display is the
    // encode, not the linear value, so mid-gray (0.214 linear) shows as half.
    try std.testing.expectEqual(@as(f32, 0), findStops(.{ .r = 1, .g = 0.5, .b = 0, .a = 1 }));
    try std.testing.expectEqual(@as(f32, 0), findStops(.black));
    const gray = toDisplay(.{ .r = 0.214, .g = 0.214, .b = 0.214, .a = 1 }, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), gray[0], 1e-3);
}

test "a field name reads as a label" {
    try std.testing.expectEqualStrings("Gravity scale", comptime title("gravity_scale"));
    try std.testing.expectEqualStrings("X", comptime title("x"));
}

/// Runs `draw` inside one window of a headless ImGui frame — no device, no font upload: with
/// `renderer_has_textures` set, ImGui builds its font atlas lazily and asks for textures in the draw
/// data, which nothing here reads.
fn testFrame(draw: anytype, args: anytype) !void {
    const context = ig.createContext(null).?;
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
            return T == engine.renderer2d.sprite.SpriteRef;
        }
        pub fn edit(self: *@This(), comptime T: type, label: ?[:0]const u8, value: *T) bool {
            _ = label;
            _ = value;
            self.sprite_refs += 1;
            return false;
        }
    };
    // An app's component holding a sprite two levels down, the engine's `Sprite` holding one, and one
    // on its own: an inspector that asks its overrides only at the top counts one, not three.
    const Pickup = struct { icon: struct { sprite: engine.renderer2d.sprite.SpriteRef, scale: f32 = 1 }, sound: ?u32 = null };
    var overrides: Overrides = .{};
    var pickup = engine.scene.storage.makeDefault(Pickup);
    var sprite = engine.scene.storage.makeDefault(engine.renderer2d.sprite.Sprite);
    var ref = engine.scene.storage.makeDefault(engine.renderer2d.sprite.SpriteRef);
    const inspector: Inspector(Overrides) = .{ .overrides = &overrides };
    try testFrame(struct {
        fn draw(i: Inspector(Overrides), p: *Pickup, s: *engine.renderer2d.sprite.Sprite, r: *engine.renderer2d.sprite.SpriteRef) void {
            _ = i.editFields(Pickup, p);
            _ = i.editFields(engine.renderer2d.sprite.Sprite, s);
            _ = i.editFields(engine.renderer2d.sprite.SpriteRef, r);
        }
    }.draw, .{ inspector, &pickup, &sprite, &ref });
    try std.testing.expectEqual(@as(usize, 3), overrides.sprite_refs);
}

test "an override may hand the fields it does not draw back to reflection" {
    const Overrides = struct {
        sprite_refs: usize = 0,
        pub fn handles(comptime T: type) bool {
            return T == engine.renderer2d.sprite.SpriteRef;
        }
        pub fn edit(self: *@This(), comptime T: type, label: ?[:0]const u8, value: *T) bool {
            _ = label;
            _ = value;
            self.sprite_refs += 1;
            return false;
        }
    };
    // Two of the overridden type: the first drawn by the caller, so only the second is reflection's.
    // A skip list that is ignored counts two.
    const Pair = struct { first: engine.renderer2d.sprite.SpriteRef, second: engine.renderer2d.sprite.SpriteRef };
    var overrides: Overrides = .{};
    var pair = engine.scene.storage.makeDefault(Pair);
    const inspector: Inspector(Overrides) = .{ .overrides = &overrides };
    try testFrame(struct {
        fn draw(i: Inspector(Overrides), p: *Pair) void {
            if (!beginTable()) return;
            defer ig.endTable();
            _ = i.editOtherFields(Pair, p, &.{"first"});
        }
    }.draw, .{ inspector, &pair });
    try std.testing.expectEqual(@as(usize, 1), overrides.sprite_refs);
}

test "the built-in panels and reflection draw every engine component without an override" {
    // Nothing to assert beyond running: every widget path, through a frame, under ImGui's own checks
    // (an unbalanced ID or tree push asserts in `end`). Every component a scene may hold, so one the
    // engine gains is drawn here the day it is added — a type the walk cannot edit is a compile error.
    const Everything = struct {
        components: engine.scene2d.Components,
        components_3d: engine.scene3d.Components,
        settings_3d: engine.scene3d.Settings,
        // Not a component, but authored data an editor edits by this walk: lists nested two deep.
        animator: engine.animation.Animator,
        list: [2]?math.Vec2f,
        choice: union(enum) { none, value: f32, nested: struct { flag: bool } },
    };
    var value = engine.scene.storage.makeDefault(Everything);
    // The body's other shape, so both of its panel's branches are drawn.
    value.components.body.collider = .{ .shape = .{ .box = .{ .size = .{ .x = 2, .y = 2 } } } };
    // Lists with items, nested two deep, so each item's row and its Remove button are drawn too.
    const animator = &value.animator;
    try animator.states.append(.{ .name = try .fromText("idle") });
    var transition: engine.animation.Animator.Transition = .{ .to = try .fromText("idle") };
    try transition.when.append(.{ .parameter = try .fromText("grounded"), .is = .{ .above = 0.5 } });
    try animator.transitions.append(transition);
    try testFrame(struct {
        fn draw(v: *Everything) void {
            _ = editFields(Everything, v);
            _ = editFields(engine.scene.Tag, &v.components.tag);
            _ = editFields(engine.scene3d.Settings, &v.settings_3d);
        }
    }.draw, .{&value});
}

test "a body drawn with its collider read-only draws every row and stays balanced" {
    // An unbalanced disabled scope asserts in ImGui's `end`; both shapes, so each branch is inside it.
    var round: BodyDesc = .{ .collider = .{ .shape = .{ .circle = .{ .radius = 0.5 } } } };
    var square: BodyDesc = .{ .collider = .{ .shape = .{ .box = .{ .size = .{ .x = 1, .y = 1 } } } } };
    try testFrame(struct {
        fn draw(first: *BodyDesc, second: *BodyDesc) void {
            if (!beginTable()) return;
            defer ig.endTable();
            _ = editBody(null, first, .{ .collider_read_only = true });
            _ = editBody("Second", second, .{ .collider_read_only = true });
        }
    }.draw, .{ &round, &square });
}

test "a 3D rotation shows the angles it was typed in while it is the one they made, and its own after" {
    const Seen = struct { typed: [3]f32, after_typing: [3]f32, other: [3]f32, unit: bool, other_rotation: math.Quat };
    var seen: Seen = undefined;
    seen.other_rotation = math.Quat.fromEuler(.{ .x = 0.2, .y = -0.5, .z = 0.1 });
    try testFrame(struct {
        fn draw(out: *Seen) void {
            const storage = ig.getStateStorage().?;
            const kept: KeptAngles = .init();
            // A yaw of 190° makes the same rotation as −170°, which is what reading it back gives.
            out.typed = .{ 30, 190, 0 };
            const rotation = kept.keep(storage, out.typed);
            out.unit = rotation.isUnit();
            out.after_typing = kept.shown(storage, rotation);
            out.other = kept.shown(storage, out.other_rotation);
        }
    }.draw, .{&seen});
    try std.testing.expectEqual(seen.typed, seen.after_typing);
    try std.testing.expect(seen.unit);
    // Another rotation shows its own angles: 0.2, −0.5 and 0.1 radians.
    try std.testing.expectApproxEqAbs(@as(f32, 11.459), seen.other[0], 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, -28.648), seen.other[1], 1e-2);
    try std.testing.expectApproxEqAbs(@as(f32, 5.730), seen.other[2], 1e-2);
}

test "no turn reads as zero degrees, never negative zero" {
    var shown: [3]f32 = undefined;
    try testFrame(struct {
        fn draw(out: *[3]f32) void {
            out.* = (KeptAngles.init()).shown(ig.getStateStorage().?, .identity);
        }
    }.draw, .{&shown});
    for (shown) |angle| try std.testing.expect(!std.math.signbit(angle));
}

test "a 3D transform is drawn as its panel and stays balanced" {
    var transform: math.Transform3D = .{ .position = .{ .x = 1, .y = 2, .z = 3 }, .rotation = math.Quat.fromEuler(.{ .x = 0.1, .y = 0.2, .z = 0.3 }) };
    try testFrame(struct {
        fn draw(value: *math.Transform3D) void {
            _ = editFields(struct { transform: math.Transform3D }, @ptrCast(value));
        }
    }.draw, .{&transform});
}
