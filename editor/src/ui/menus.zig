//! The menu bar, the toolbar, the status bar and the confirm dialog. What each item does, and when, is
//! its command's (`Commands`).

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const panels = @import("panels.zig");
const icons = @import("icons.zig");
const theme = @import("theme.zig");
const Status = @import("Status.zig");
const Commands = @import("Commands.zig");

const ig = imgui.ig;

pub fn showMenuBar(self: *Application) !void {
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    const commands = &self.commands;
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (self.prefab_document != null) {
            commands.menuItem(.back_to_scene);
            ig.separator();
        }
        inline for (.{ .new_scene, .new_prefab }) |id| commands.menuItem(id);
        try showSceneMenus(self);
        ig.separator();
        inline for (.{ .new_project, .open_project }) |id| commands.menuItem(id);
        try showProjectMenu(self);
        ig.separator();
        inline for (.{ .save, .revert }) |id| commands.menuItem(id);
        ig.separator();
        commands.menuItem(.export_game);
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        inline for (.{ .undo, .redo }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .cut, .copy, .paste, .duplicate, .delete }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .new_entity, .new_child, .rename, .unparent, .save_as_prefab }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .move_tool, .rotate_tool, .scale_tool, .local_axes, .snap }) |id| commands.menuItem(id);
        ig.separator();
        commands.menuItem(.brush);
        ig.separator();
        commands.menuItem(.select_all);
        ig.separator();
        commands.menuItem(.command_palette);
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        if (ig.beginMenu("Panels")) {
            defer ig.endMenu();
            if (panels.menu(&self.settings.open)) self.settings.save(self.ctx.allocator, self.ctx.io);
        }
        ig.separator();
        inline for (.{ .frame_selection, .grid, .colliders, .lighting, .imgui_demo }) |id| commands.menuItem(id);
        ig.separator();
        commands.menuItem(.reset_layout);
    }
    if (ig.beginMenu("Game")) {
        defer ig.endMenu();
        inline for (.{ .play, .pause, .step, .restart_play }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .build_game, .run_game }) |id| commands.menuItem(id);
    }
}

/// File → Open scene, every scene the registry lists, and File → Recent, the project's scenes opened
/// last but the one open. Off while the game plays, and while a prefab is edited over the scene.
fn showSceneMenus(self: *Application) !void {
    const offered = !self.play.playing() and self.prefab_document == null;
    if (ig.beginMenuEx(icons.scene ++ "  Open scene", offered)) {
        defer ig.endMenu();
        if (self.registry_index.scenes.len == 0) ig.textDisabled("The registry lists no scenes.");
        for (self.registry_index.scenes) |entry| {
            const current = self.registry_index.findBySource(RegistryIndex.Scene, self.ctx.allocator, &.{entry}, self.document.scene_path) catch null;
            if (ig.menuItemEx(entry.name, entry.source_path.ptr, current != null, true)) {
                const path = try self.registry_index.sourcePath(self.ctx.allocator, entry.source_path);
                defer self.ctx.allocator.free(path);
                try self.openScene(path, false);
            }
        }
    }
    const open = self.document.scene_path;
    if (ig.beginMenuEx("Recent", offered)) {
        defer ig.endMenu();
        var listed = false;
        var recent = self.settings.findScenesIn(self.paths().build_root);
        while (recent.next()) |path| {
            if (std.mem.eql(u8, path, open)) continue;
            listed = true;
            var label: [128:0]u8 = undefined;
            const name = imgui.c_string.terminate(&label, std.fs.path.basename(path));
            if (ig.menuItemEx(name, null, false, true)) {
                // Copied: opening reorders the list the label points into.
                const chosen = try self.ctx.allocator.dupe(u8, path);
                defer self.ctx.allocator.free(chosen);
                try self.openScene(chosen, false);
                break;
            }
            ig.setItemTooltip("%s", path.ptr);
        }
        if (!listed) ig.textDisabled("No other scene of this project opened yet.");
    }
}

/// File → Recent projects: the projects opened last but this one. Off while the game plays.
fn showProjectMenu(self: *Application) !void {
    if (!ig.beginMenuEx("Recent projects", !self.play.playing() and self.prefab_document == null)) return;
    defer ig.endMenu();
    var listed = false;
    for (self.recent_projects.projects.paths.items) |project| {
        if (std.mem.eql(u8, project, self.paths().build_root)) continue;
        listed = true;
        if (ig.menuItemEx(std.fs.path.basename(project).ptr, null, false, true)) {
            // Copied: opening reorders the list the label points into.
            const chosen = try self.ctx.allocator.dupe(u8, project);
            defer self.ctx.allocator.free(chosen);
            try self.openProject(chosen, false);
            break;
        }
        ig.setItemTooltip("%s", project.ptr);
    }
    if (!listed) ig.textDisabled("No other project opened yet.");
}

/// The toolbar's middle.
const play_controls = [_]Commands.Id{ .play, .pause, .step };
/// Its right, a separator between the two.
const project_controls = [_]Commands.Id{ .build_game, .run_game, .command_palette };

/// Under the menu, in three groups: on the left what edits and shows the scene — Back from a prefab,
/// the gizmo's handles, the grid and its step, colliders and lighting; play, pause and step in the
/// middle of the window; Build, Run and the palette on the right. Each a command's glyph, its name, key
/// and purpose on hover, pressed while it is on. A window too narrow pushes a group right rather than
/// over the one before it.
pub fn showToolbar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##toolbar", ig.getMainViewport().?, .up, ig.getFrameHeight() + 8, .{ .no_scrollbar = true, .no_saved_settings = true })) return;
    const commands = &self.commands;
    const style = ig.getStyle().?;
    if (self.prefab_document != null) {
        commands.iconButton(.back_to_scene);
        ig.sameLine();
        drawSeparator();
    }
    inline for (.{ .move_tool, .rotate_tool, .scale_tool, .local_axes }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    drawSeparator();
    inline for (.{ .grid, .snap }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    ig.setNextItemWidth(4 * ig.getFrameHeight());
    _ = ig.dragFloatEx("##step", &self.view.grid_step, 0.05, 0.05, 64, "step %.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("The grid's step in world units");
    ig.sameLine();
    drawSeparator();
    inline for (.{ .colliders, .lighting }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }

    const width = ig.getWindowWidth();
    const middle = measureGroup(commands, &play_controls, 0);
    ig.setCursorPosX(@max(ig.getCursorPosX(), (width - middle) / 2));
    for (play_controls) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }

    const separator = ig.calcTextSize("|").x + style.item_spacing.x;
    const right = measureGroup(commands, &project_controls, separator);
    ig.setCursorPosX(@max(ig.getCursorPosX() + separator, width - right - style.window_padding.x));
    inline for (.{ .build_game, .run_game }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    drawSeparator();
    commands.iconButton(.command_palette);
}

/// How wide `ids`' buttons draw in a row, with `extra` for what sits between them.
fn measureGroup(commands: *const Commands, ids: []const Commands.Id, extra: f32) f32 {
    var width = extra + @as(f32, @floatFromInt(ids.len - 1)) * ig.getStyle().?.item_spacing.x;
    for (ids) |id| width += commands.iconButtonWidth(id);
    return width;
}

fn drawSeparator() void {
    ig.textDisabled("|");
    ig.sameLine();
}

/// The answer to an action that would lose unsaved edits — closing the window, reverting the scene,
/// opening another scene or project, switching to a project built while there were edits — asked as a
/// modal until the user gives one.
pub fn showConfirmDialog(self: *Application) !void {
    const action = self.confirm orelse return;
    // One id, `###confirm`, whatever the title says.
    const title = "Unsaved changes###confirm";
    if (!ig.isPopupOpen(title, .{})) ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    var name_buffer: [128:0]u8 = undefined;
    const scene_name = imgui.c_string.terminate(&name_buffer, std.fs.path.basename(self.document.scene_path)).ptr;
    // What is in front: the prefab over the scene, or the scene.
    var editing_buffer: [128:0]u8 = undefined;
    const editing_name = imgui.c_string.terminate(&editing_buffer, self.editing().findName()).ptr;
    switch (action) {
        .quit => {
            if (self.prefab_document != null) ig.text("Save the changes to %s and %s before closing?", editing_name, scene_name) else ig.text("Save the changes to %s before closing?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.saveAll();
                // A failed save keeps the editor open, with the reason in the status bar and the log.
                if (!self.hasUnsavedEdits()) self.quit = true;
                closeConfirm(self);
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.quit = true;
                closeConfirm(self);
            }
        },
        .revert => {
            ig.text("Throw away the changes to %s and reload it?", editing_name);
            ig.separator();
            if (ig.button("Revert")) {
                try self.editing().revert();
                closeConfirm(self);
            }
        },
        .open_prefab => |handle| {
            ig.text("Save the changes to %s before editing another prefab?", editing_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.editing().save();
                if (!self.editing().history.isDirty()) {
                    self.openPrefab(handle, true);
                    closeConfirm(self);
                }
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.openPrefab(handle, true);
                closeConfirm(self);
            }
        },
        .leave_prefab => {
            ig.text("Save the changes to %s before going back to %s?", editing_name, scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.editing().save();
                if (!self.editing().history.isDirty()) {
                    self.leavePrefab(true);
                    closeConfirm(self);
                }
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.leavePrefab(true);
                closeConfirm(self);
            }
        },
        .switch_project => {
            const name: [*:0]const u8 = if (self.built_to_open) |waiting| waiting.paths.name.ptr else "the project";
            ig.text("%s is built. Save the changes to %s before opening it?", name, scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                if (!self.document.history.isDirty()) {
                    // Answered: the confirm goes without dropping what it was about.
                    self.confirm = null;
                    ig.closeCurrentPopup();
                    self.switchToBuilt();
                    return;
                }
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.confirm = null;
                ig.closeCurrentPopup();
                self.switchToBuilt();
                return;
            }
        },
        .open_project => |path| {
            ig.text("Save the changes to %s before opening another project?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                if (!self.document.history.isDirty()) try openProjectConfirmed(self, path);
            }
            ig.sameLine();
            if (ig.button("Don't save")) try openProjectConfirmed(self, path);
        },
        .open => |path| {
            ig.text("Save the changes to %s before opening another scene?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                if (!self.document.history.isDirty()) try openConfirmed(self, path);
            }
            ig.sameLine();
            if (ig.button("Don't save")) try openConfirmed(self, path);
        },
    }
    ig.sameLine();
    if (ig.button("Cancel")) closeConfirm(self);
}

fn closeConfirm(self: *Application) void {
    self.clearConfirm();
    ig.closeCurrentPopup();
}

/// The project the confirm dialog was holding, opened now that its answer is in.
fn openProjectConfirmed(self: *Application, path: [:0]u8) !void {
    try self.openProject(path, true);
    closeConfirm(self);
}

/// The scene the confirm dialog was holding, opened now that its answer is in.
fn openConfirmed(self: *Application, path: [:0]u8) !void {
    // The answer is given — saved, or let go — so it opens without asking again. The edits are dropped
    // only if it opens: one that cannot be read leaves them, still unsaved.
    try self.openScene(path, true);
    closeConfirm(self);
}

pub fn showStatusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    ig.textDisabled("%s", self.paths().name.ptr);
    var name_buffer: [128:0]u8 = undefined;
    const scene_name = imgui.c_string.terminate(&name_buffer, std.fs.path.basename(self.document.scene_path));
    if (self.prefab_document) |*prefab| {
        var prefab_buffer: [128:0]u8 = undefined;
        const prefab_name = imgui.c_string.terminate(&prefab_buffer, prefab.findName());
        const modified: [*:0]const u8 = if (prefab.history.isDirty()) " *" else "";
        ig.text(icons.prefab ++ "  %s%s", prefab_name.ptr, modified);
        ig.textDisabled("over %s%s", scene_name.ptr, @as([*:0]const u8, if (self.document.history.isDirty()) " *" else ""));
    } else {
        const modified: [*:0]const u8 = if (self.document.history.isDirty()) " *" else "";
        ig.text(icons.scene ++ "  %s%s", scene_name.ptr, modified);
        ig.textDisabled("%d entities", @as(c_int, @intCast(self.document.scene.count())));
    }
    if (self.play.playing()) {
        const state: [*:0]const u8 = if (self.play.paused) icons.pause ++ "  paused" else icons.play ++ "  playing";
        ig.textColored(theme.playing, "%s", state);
    }
    if (self.project.isBuilding()) ig.textColored(theme.playing, icons.busy ++ "  building");
    if (self.project.isGameRunning()) ig.textColored(theme.playing, icons.run ++ "  game running");
    var said: [Status.capacity:0]u8 = undefined;
    ig.textDisabled("%s", imgui.c_string.terminate(&said, self.status.message.text()).ptr);
}
