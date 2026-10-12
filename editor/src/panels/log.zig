//! The Log panel: what the program logged (`log.zig`).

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

/// Along the bottom: the scene and whether it is saved, what the editor last did, play state, frame rate.
/// The program's log — the editor's own messages and the engine's — newest at the bottom, following it
/// while scrolled to the bottom.
pub fn logPanel(self: *Application) void {
    defer ig.end();
    if (!ig.begin(layout.log, null, .{})) return;
    if (ig.button("Clear")) program_log.buffer.clear(self.runtime_ctx.io);
    ig.sameLine();
    _ = ig.checkbox("Debug", &self.log_show_debug);
    ig.separator();
    if (!ig.beginChild("##lines", .{ .x = 0, .y = 0 }, .{}, .{ .horizontal_scrollbar = true })) {
        ig.endChild();
        return;
    }
    defer ig.endChild();
    const following = ig.getScrollY() >= ig.getScrollMaxY();
    for (program_log.buffer.snapshot(self.runtime_ctx.io, &self.log_lines)) |*line| {
        const colour: ig.Vec4 = switch (line.level) {
            .err => theme.log_error,
            .warn => theme.log_warning,
            .info => theme.log_info,
            .debug => if (self.log_show_debug) theme.log_debug else continue,
        };
        ig.pushStyleColorImVec4(.text, colour);
        ig.textUnformattedEx(line.text().ptr, line.text().ptr + line.text().len);
        ig.popStyleColor();
    }
    if (following) ig.setScrollHereY(1);
}
