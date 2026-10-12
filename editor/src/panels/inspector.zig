//! The Inspector panel: the selection's components, through `imgui_integration.inspector` with the
//! editor's widgets, an edit carried to every selected entity.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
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
const Hosted = Application.Hosted;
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
                        engine.scene.copyChanged(T, &before, value, self.scene.get(uuid, component).?);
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
