//! The menu bar, the toolbar, the status bar and the confirm dialog. What each item does, and when, is
//! its command's (`Commands`).

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const RegistryIndex = @import("../assets/RegistryIndex.zig");
const panels = @import("panels.zig");
const icons = @import("icons.zig");
const theme = @import("theme.zig");

const ig = imgui.ig;

pub fn menuBar(self: *Application) !void {
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    const commands = &self.commands;
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        commands.menuItem(.new_scene);
        try sceneMenus(self);
        ig.separator();
        commands.menuItem(.open_project);
        try projectMenu(self);
        ig.separator();
        inline for (.{ .save, .revert }) |id| commands.menuItem(id);
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        inline for (.{ .undo, .redo }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .cut, .copy, .paste, .duplicate, .delete }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .new_entity, .unparent, .save_as_prefab }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .select_all, .frame_selection }) |id| commands.menuItem(id);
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
        inline for (.{ .colliders, .lighting, .grid, .snap, .imgui_demo }) |id| commands.menuItem(id);
        ig.separator();
        commands.menuItem(.reset_layout);
    }
    if (ig.beginMenu("Play")) {
        defer ig.endMenu();
        inline for (.{ .play, .pause, .step, .restart_play }) |id| commands.menuItem(id);
    }
    if (ig.beginMenu("Project")) {
        defer ig.endMenu();
        inline for (.{ .build_game, .run_game, .export_game }) |id| commands.menuItem(id);
        ig.separator();
        commands.menuItem(.new_project);
    }
}

/// File → Open scene, every scene the registry lists, and File → Recent, the project's scenes opened
/// last but the one open. Off while the game plays.
fn sceneMenus(self: *Application) !void {
    const playing = self.play.playing();
    if (ig.beginMenuEx(icons.scene ++ "  Open scene", !playing)) {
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
    const others = others: {
        var recent = self.settings.findScenesIn(self.paths().build_root);
        while (recent.next()) |path| if (!std.mem.eql(u8, path, open)) break :others true;
        break :others false;
    };
    if (ig.beginMenuEx("Recent", !playing and others)) {
        defer ig.endMenu();
        var recent = self.settings.findScenesIn(self.paths().build_root);
        while (recent.next()) |path| {
            if (std.mem.eql(u8, path, open)) continue;
            var label: [128]u8 = undefined;
            const name = std.fmt.bufPrintSentinel(&label, "{s}", .{std.fs.path.basename(path)}, 0) catch continue;
            if (ig.menuItemEx(name, null, false, true)) {
                // Copied: opening reorders the list the label points into.
                const chosen = try self.ctx.allocator.dupe(u8, path);
                defer self.ctx.allocator.free(chosen);
                try self.openScene(chosen, false);
                break;
            }
            ig.setItemTooltip("%s", path.ptr);
        }
    }
}

/// File → Recent projects: the projects opened last but this one. Off while the game plays.
fn projectMenu(self: *Application) !void {
    const others = for (self.recent_projects.projects.items) |project| {
        if (!std.mem.eql(u8, project, self.paths().build_root)) break true;
    } else false;
    if (!ig.beginMenuEx("Recent projects", !self.play.playing() and others)) return;
    defer ig.endMenu();
    for (self.recent_projects.projects.items) |project| {
        if (std.mem.eql(u8, project, self.paths().build_root)) continue;
        if (ig.menuItemEx(std.fs.path.basename(project).ptr, null, false, true)) {
            // Copied: opening reorders the list the label points into.
            const chosen = try self.ctx.allocator.dupe(u8, project);
            defer self.ctx.allocator.free(chosen);
            try self.openProject(chosen, false);
            break;
        }
        ig.setItemTooltip("%s", project.ptr);
    }
}

/// Under the menu: play controls, the gizmo's handles, the grid and its step, what the viewport shows,
/// undo and redo, Build and Run, and the palette — each a command's glyph, its name, key and purpose
/// on hover, pressed while it is on.
pub fn toolbar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##toolbar", ig.getMainViewport().?, .up, ig.getFrameHeight() + 8, .{ .no_scrollbar = true, .no_saved_settings = true })) return;
    const commands = &self.commands;
    inline for (.{ .play, .pause, .step }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    separator();
    inline for (.{ .move_tool, .rotate_tool, .scale_tool, .local_axes }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    separator();
    inline for (.{ .grid, .snap }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    ig.setNextItemWidth(4 * ig.getFrameHeight());
    _ = ig.dragFloatEx("##step", &self.view.grid_step, 0.05, 0.05, 64, "step %.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("The grid's step in world units");
    ig.sameLine();
    separator();
    inline for (.{ .colliders, .lighting }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    separator();
    inline for (.{ .undo, .redo }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    separator();
    inline for (.{ .build_game, .run_game }) |id| {
        commands.iconButton(id);
        ig.sameLine();
    }
    commands.iconButton(.command_palette);
}

fn separator() void {
    ig.textDisabled("|");
    ig.sameLine();
}

/// The answer to an action that would lose unsaved edits — closing the window, reverting the scene,
/// opening another scene or project — or to leaving for a new project's editor, asked as a modal until
/// the user gives one.
pub fn confirmDialog(self: *Application) !void {
    const action = self.confirm orelse return;
    // One id, `###confirm`, whatever the title says.
    const title = "Unsaved changes###confirm";
    if (!ig.isPopupOpen(title, .{})) ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    var name_buffer: [128]u8 = undefined;
    const named: [:0]const u8 = std.fmt.bufPrintSentinel(&name_buffer, "{s}", .{std.fs.path.basename(self.document.scene_path)}, 0) catch "the scene";
    const scene_name = named.ptr;
    switch (action) {
        .quit => {
            ig.text("Save the changes to %s before closing?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                // A failed save keeps the editor open, with the reason in the status bar and the log.
                if (!self.document.history.dirty()) self.quit = true;
                closeConfirm(self);
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.quit = true;
                closeConfirm(self);
            }
        },
        .revert => {
            ig.text("Throw away the changes to %s and reload it?", scene_name);
            ig.separator();
            if (ig.button("Revert")) {
                try self.document.revert();
                closeConfirm(self);
            }
        },
        .switch_project => {
            const name: [*:0]const u8 = if (self.built_to_open) |waiting| waiting.paths.name.ptr else "the project";
            ig.text("%s is built. Save the changes to %s before opening it?", name, scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                if (!self.document.history.dirty()) {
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
                if (!self.document.history.dirty()) try openProjectConfirmed(self, path);
            }
            ig.sameLine();
            if (ig.button("Don't save")) try openProjectConfirmed(self, path);
        },
        .open => |path| {
            ig.text("Save the changes to %s before opening another scene?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try self.document.save();
                if (!self.document.history.dirty()) try openConfirmed(self, path);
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

pub fn statusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    ig.textDisabled("%s", self.paths().name.ptr);
    const modified: [*:0]const u8 = if (self.document.history.dirty()) " *" else "";
    var name_buffer: [128]u8 = undefined;
    const scene_name: [:0]const u8 = std.fmt.bufPrintSentinel(&name_buffer, "{s}", .{std.fs.path.basename(self.document.scene_path)}, 0) catch "scene";
    ig.text(icons.scene ++ "  %s%s", scene_name.ptr, modified);
    ig.textDisabled("%d entities", @as(c_int, @intCast(self.document.scene.count())));
    if (self.play.playing()) {
        const state: [*:0]const u8 = if (self.play.paused) icons.pause ++ "  paused" else icons.play ++ "  playing";
        ig.textColored(theme.playing, "%s", state);
    }
    if (self.project.isBuilding()) ig.textColored(theme.playing, icons.busy ++ "  building");
    if (self.project.isGameRunning()) ig.textColored(theme.playing, icons.run ++ "  game running");
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.message.text().len], self.status.message.text());
    text[self.status.message.text().len] = 0;
    ig.textDisabled("%s", &text);
}
