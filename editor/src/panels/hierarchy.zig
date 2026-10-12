//! The Hierarchy panel: every entity, by name, and the selection.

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

pub fn hierarchyPanel(self: *Application) !void {
    defer ig.end();
    if (!ig.begin(layout.hierarchy, null, .{})) return;

    const allocator = self.runtime_ctx.allocator;
    if (ig.button("New")) {
        try self.selection.set(allocator, try self.scene.create(self.prng.random(), .{}));
    }
    ig.sameLine();
    ig.beginDisabled(self.selection.count() == 0);
    if (ig.button("Duplicate")) try document.duplicateSelection(self);
    ig.endDisabled();
    ig.sameLine();
    ig.beginDisabled(self.selection.count() == 0);
    if (ig.button("Delete")) document.deleteSelection(self);
    ig.endDisabled();
    ig.separator();

    const io = ig.getIO().?;

    for (self.scene.uuids()) |uuid| {
        var label: [96]u8 = undefined;
        // The name reads; the uuid after `##` keeps each row's ImGui id unique and stable. Unnamed
        // entities show their uuid.
        const name: ?[]const u8 = if (name_component) |c| (if (self.scene.get(uuid, c)) |n| n.text() else null) else null;
        const text = (if (name) |n|
            std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ n, uuid }, 0)
        else
            std.fmt.bufPrintSentinel(&label, "{f}", .{uuid}, 0)) catch continue;
        if (ig.selectableEx(text, self.selection.contains(uuid), .{}, .{ .x = 0, .y = 0 })) {
            // As in any list: Ctrl (Cmd on a Mac) toggles one, Shift selects the range from the last pick.
            if (io.key_ctrl or io.key_super) {
                try self.selection.toggle(allocator, uuid);
            } else if (io.key_shift) {
                try self.selection.selectRange(allocator, self.scene.uuids(), uuid);
            } else try self.selection.set(allocator, uuid);
        }
    }
}
