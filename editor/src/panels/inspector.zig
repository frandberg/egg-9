//! The Inspector panel: the selection's components, through `imgui_integration.inspector` with the
//! editor's widgets, an edit carried to every selected entity.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const utils = @import("utils");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");
const Application = @import("../Application.zig");
const Viewport = @import("../Viewport.zig");
const theme = @import("../theme.zig");
const layout = @import("../layout.zig");
const program_log = @import("../log.zig");
const clipboard = @import("../clipboard.zig");
const Catalog = @import("../Catalog.zig");
const Widgets = @import("../widgets.zig").Widgets;
const handles = @import("../handles.zig");
const payload = @import("../payload.zig");
const TileEdits = @import("../TileEdits.zig");
const grid = @import("../grid.zig");
const playing = @import("../play.zig");
const scene_view = @import("../scene_view.zig");
const tiles = @import("../tiles.zig");
const menus = @import("../menus.zig");
const document = @import("../document.zig");
const hierarchy_panel = @import("../panels/hierarchy.zig");
const inspector_panel = @import("../panels/inspector.zig");
const log_panel = @import("../panels/log.zig");

const ig = imgui.ig;
const math = engine.math;
const log = std.log.scoped(.editor);

const Game = Application.Game;
const Components = Application.Components;
const Scene = Application.Scene;
const Entity = Application.Entity;
const EntityUuid = Application.EntityUuid;
const Drawing = Application.Drawing;
const transform_component = Application.transform_component;
const sprite_component = Application.sprite_component;
const body_component = Application.body_component;
const name_component = Application.name_component;
const tilemap_component = Application.tilemap_component;
const rotate_snap = Application.rotate_snap;
const scale_snap = Application.scale_snap;

pub fn inspectorPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin(layout.inspector, null, .{})) return;
    const primary = self.selection.primary orelse {
        ig.textDisabled("Nothing selected. Click a sprite, or pick one in the Hierarchy.");
        return;
    };
    if (!self.scene.contains(primary)) return;
    var text: [40]u8 = undefined;
    ig.textDisabled("%s", (std.fmt.bufPrintSentinel(&text, "{f}", .{primary}, 0) catch unreachable).ptr);
    if (self.selection.count() > 1) {
        ig.sameLine();
        ig.textDisabled("(%d selected)", @as(c_int, @intCast(self.selection.count())));
    }

    var widgets: Widgets = .{ .catalog = &self.catalog, .owned = &self.owned, .gui = self.gui, .filter = &self.sprite_filter, .brush = &self.brush, .tile_edits = &self.tile_edits };
    const inspector: imgui.inspector.Inspector(Widgets) = .{ .overrides = &widgets };

    // One header per component every selected entity has, showing the primary's. An edit is made to
    // the primary and carried to the others leaf by leaf (`copyChanged`), so dragging X moves each
    // along X and leaves its own Y. Closing a header removes the component from all of them.
    const info = @typeInfo(Components).@"struct";
    inline for (info.field_names, info.field_types) |name, T| {
        const component = @field(Scene.Component, name);
        if (selectionHas(self, component) == .all) {
            const value = self.scene.get(primary, component).?;
            ig.pushID(name);
            defer ig.popID();
            var keep = true;
            if (ig.collapsingHeaderBoolPtr(comptime imgui.inspector.title(name), &keep, .{ .default_open = true })) {
                const before = value.*;
                if (inspector.editFields(T, value)) {
                    for (self.selection.uuids()) |uuid| {
                        if (uuid.eql(primary)) continue;
                        copyChanged(T, &before, value, self.scene.get(uuid, component).?);
                    }
                }
            }
            if (!keep) for (self.selection.uuids()) |uuid| {
                _ = self.scene.remove(uuid, component);
            };
        }
    }

    ig.separator();
    // What some selected entity lacks; adding it gives each that lacks it the default.
    if (ig.beginCombo("##add", "Add component", .{})) {
        defer ig.endCombo();
        inline for (info.field_names, info.field_types) |name, T| {
            const component = @field(Scene.Component, name);
            if (selectionHas(self, component) != .all and ig.selectable(comptime imgui.inspector.title(name))) {
                for (self.selection.uuids()) |uuid| {
                    if (!self.scene.has(uuid, component)) self.scene.add(uuid, component, engine.scene.defaultValue(T)) catch unreachable;
                }
            }
        }
    }
    if (self.selection.count() > 1) {
        // Components only some of the selection has are not shown, so say so rather than let them seem
        // missing.
        var partial: usize = 0;
        inline for (info.field_names) |name| {
            if (selectionHas(self, @field(Scene.Component, name)) == .some) partial += 1;
        }
        if (partial > 0) ig.textDisabled("%d component(s) on only some of the selection are not shown.", @as(c_int, @intCast(partial)));
    }

    // A name the atlas lacks — from an older export, or typed into the file — would otherwise show only
    // as the sprite vanishing from the viewport.
    if (self.scene.has(primary, transform_component) and self.scene.has(primary, sprite_component)) {
        if (self.drawing.sprite(&self.scene, &self.owned, primary)) |_| {} else |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw: %s", @errorName(err).ptr);
        }
    }
    if (tilemap_component) |component| if (self.scene.has(primary, component) and self.scene.has(primary, transform_component)) {
        if (self.drawing.failure(primary)) |err| {
            ig.textColored(.{ .x = 1, .y = 0.4, .z = 0.4, .w = 1 }, "cannot draw tilemap: %s", @errorName(err).ptr);
        }
    };
}

/// Whether every selected entity has `component`, some do, or none.
pub fn selectionHas(self: *Application, comptime component: Scene.Component) enum { all, some, none } {
    var with: usize = 0;
    for (self.selection.uuids()) |uuid| {
        if (self.scene.has(uuid, component)) with += 1;
    }
    if (with == 0) return .none;
    return if (with == self.selection.count()) .all else .some;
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
/// The editor's, not `engine.scene`'s, where it lived for a while: carrying one edit across a
/// selection is how this inspector behaves, not an operation on a scene a game would make.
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
                inline else => |*variant, known| {
                    const name = @tagName(known);
                    copyChanged(@TypeOf(variant.*), &@field(before.*, name), variant, &@field(target.*, name));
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
        .@"struct" => utils.isBoundedString(T) or utils.isBoundedArray(T) or utils.isUuid(T) or std.meta.hasFn(T, "jsonStringify"),
        .@"union", .optional, .array => false,
        else => true,
    };
}

const TestVec = struct { x: f32, y: f32 };
const TestShape = union(enum) { circle: struct { radius: f32 }, box: struct { half: TestVec } };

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
