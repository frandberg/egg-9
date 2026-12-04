//! What the editor shows while no project is open: New project and Open project, the projects opened
//! last, and what was last said — a project being built to be opened, why one could not be — with the
//! Log beside it for a build's lines.

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const icons = @import("icons.zig");
const theme = @import("theme.zig");
const Status = @import("Status.zig");

const ig = imgui.ig;

pub fn show(app: *Application) std.mem.Allocator.Error!void {
    const viewport = ig.getMainViewport().?;
    ig.setNextWindowPosEx(.{ .x = viewport.work_pos.x + viewport.work_size.x / 2, .y = viewport.work_pos.y + viewport.work_size.y * 0.3 }, .always, .{ .x = 0.5, .y = 0.5 });
    defer ig.end();
    if (!ig.begin("egg-9###welcome", null, .{ .no_collapse = true, .no_resize = true, .no_move = true, .always_auto_resize = true, .no_saved_settings = true })) return;
    ig.text("No project is open.");
    ig.spacing();
    const busy = app.project.isBuilding();
    ig.beginDisabled(busy);
    if (ig.button(icons.new_project ++ "  New project…")) app.project_dialog.begin(.new_project, app);
    ig.sameLine();
    if (ig.button(icons.open_project ++ "  Open project…")) app.folder_pick = .open_project;
    const recent = app.recent_projects.projects.paths.items;
    if (recent.len > 0) {
        ig.separatorText("Recent projects");
        for (recent) |project| {
            if (ig.selectable(std.fs.path.basename(project).ptr)) {
                // Copied: opening reorders the list the label points into.
                const chosen = try app.ctx.allocator.dupe(u8, project);
                defer app.ctx.allocator.free(chosen);
                try app.openProject(chosen, false);
                break;
            }
            ig.setItemTooltip("%s", project.ptr);
        }
    }
    ig.endDisabled();
    ig.separator();
    if (busy) ig.textColored(theme.playing, icons.busy ++ "  building");
    var said: [Status.capacity:0]u8 = undefined;
    ig.textWrapped("%s", imgui.c_string.terminate(&said, app.status.message.text()).ptr);
    // The Log beside it: a build's lines, and why a project could not be opened.
    var log_open = true;
    app.log_panel.show(app.ctx.io, &log_open);
}
