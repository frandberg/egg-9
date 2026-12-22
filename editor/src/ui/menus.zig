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
const collection_menus = @import("collection_menus.zig");

const ig = imgui.ig;

/// One menu of the bar: its title and what it holds, in order.
const Menu = struct { title: [:0]const u8, items: []const Item };

/// What a menu holds.
const Item = union(enum) {
    command: Commands.Id,
    /// A command and a separator after it, shown only while a prefab is edited over the scene.
    prefab_command: Commands.Id,
    separator,
    /// Open scene ▸ and Recent ▸ (`showSceneMenus`).
    scene_menus,
    /// Recent projects ▸ (`showRecentProjectsMenu`).
    recent_projects,
    /// Panels ▸, each panel's checkbox (`panels.menu`).
    panels,
    /// Add to collection ▸ and Remove from collection ▸ (`collection_menus`), New… among them.
    collection_menus,
};

/// The menu bar: every command is in it (a test checks), where its key is shown.
const menu_bar = [_]Menu{
    .{ .title = "File", .items = &.{
        .{ .prefab_command = .back_to_scene },
        .{ .command = .new_scene_2d },
        .{ .command = .new_scene_3d },
        .{ .command = .new_prefab },
        .{ .command = .new_animator },
        .scene_menus,
        .separator,
        .{ .command = .new_project },
        .{ .command = .open_project },
        .recent_projects,
        .separator,
        .{ .command = .save },
        .{ .command = .revert },
        .separator,
        .{ .command = .export_game },
    } },
    .{ .title = "Edit", .items = &.{
        .{ .command = .undo },       .{ .command = .redo },           .separator,
        .{ .command = .cut },        .{ .command = .copy },           .{ .command = .paste },
        .{ .command = .duplicate },  .{ .command = .delete },         .separator,
        .{ .command = .new_entity }, .{ .command = .new_child },      .{ .command = .rename },
        .{ .command = .unparent },   .{ .command = .save_as_prefab }, .collection_menus,
        .separator,                  .{ .command = .move_tool },      .{ .command = .rotate_tool },
        .{ .command = .scale_tool }, .{ .command = .local_axes },     .{ .command = .snap },
        .separator,                  .{ .command = .brush },          .separator,
        .{ .command = .select_all }, .separator,                      .{ .command = .command_palette },
    } },
    .{ .title = "View", .items = &.{
        .panels,                          .separator,
        .{ .command = .frame_selection }, .{ .command = .grid },
        .{ .command = .colliders },       .{ .command = .lighting },
        .{ .command = .imgui_demo },      .separator,
        .{ .command = .reset_layout },
    } },
    .{ .title = "Rig", .items = &.{
        .{ .command = .new_rig },   .separator,
        .{ .command = .add_bone },  .separator,
        .{ .command = .rig_build }, .{ .command = .rig_pose },
        .{ .command = .rig_rest },  .{ .command = .save_pose },
        .separator,                 .{ .command = .link_sides },
        .separator,                 .{ .command = .close_rig },
    } },
    .{ .title = "Game", .items = &.{
        .{ .command = .play },     .{ .command = .pause }, .{ .command = .step }, .{ .command = .restart_play }, .separator,
        .{ .command = .run_game },
    } },
};

pub fn showMenuBar(self: *Application) Application.OpenSceneError!void {
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    for (menu_bar) |menu| {
        if (!ig.beginMenu(menu.title)) continue;
        defer ig.endMenu();
        for (menu.items) |item| switch (item) {
            .command => |id| self.commands.menuItem(id),
            .prefab_command => |id| if (self.prefab_document != null) {
                self.commands.menuItem(id);
                ig.separator();
            },
            .separator => ig.separator(),
            .scene_menus => try showSceneMenus(self),
            .recent_projects => try showRecentProjectsMenu(self),
            .collection_menus => switch (self.editing()) {
                inline else => |document, format| try collection_menus.show(format, &self.commands, document),
            },
            .panels => if (ig.beginMenu("Panels")) {
                defer ig.endMenu();
                if (panels.showMenu(&self.settings.open)) self.settings.save(self.ctx.allocator, self.ctx.io);
            },
        };
    }
}

/// File → Open scene, every scene the registry lists, and File → Recent, the project's scenes opened
/// last but the one open. Off while the game plays, and while a prefab is edited over the scene.
fn showSceneMenus(self: *Application) !void {
    const offered = !self.play.isPlaying() and self.prefab_document == null;
    if (ig.beginMenuEx(icons.scene ++ "  Open scene", offered)) {
        defer ig.endMenu();
        if (self.registry_index.scenes.len == 0) ig.textDisabled("The registry lists no scenes.");
        for (self.registry_index.scenes) |entry| {
            const current = self.registry_index.findBySource(RegistryIndex.Scene, self.ctx.allocator, &.{entry}, self.scenePath()) catch null;
            if (ig.menuItemEx(entry.name, entry.source_path.ptr, current != null, true)) {
                const path = try self.registry_index.makeSourcePath(self.ctx.allocator, entry.source_path);
                defer self.ctx.allocator.free(path);
                try self.openScene(path, false);
            }
        }
    }
    const open = self.scenePath();
    if (ig.beginMenuEx("Recent scenes", offered)) {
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
fn showRecentProjectsMenu(self: *Application) !void {
    if (!ig.beginMenuEx("Recent projects", !self.play.isPlaying() and self.prefab_document == null)) return;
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
/// Its right: the project's, then the palette, a separator between them.
const project_controls = [_]Commands.Id{.run_game};

/// Under the menu, in three groups, each command's glyph (`editor/CLAUDE.md`): what edits and shows the
/// scene on the left, play in the middle of the window, the project and the palette on the right.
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
    _ = ig.dragFloatEx("##step", &self.view_options.grid_step, 0.05, 0.05, 64, "%.2f", .{ .clamp_on_input = true });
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
    const right = measureGroup(commands, &project_controls, 0) + style.item_spacing.x + separator + commands.iconButtonWidth(.command_palette);
    ig.setCursorPosX(@max(ig.getCursorPosX() + separator, width - right - style.window_padding.x));
    for (project_controls) |id| {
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
pub fn showConfirmDialog(self: *Application) Application.OpenSceneError!void {
    const action = self.confirm orelse return;
    // One id, `###confirm`, whatever the title says.
    const title = "Unsaved changes###confirm";
    if (!ig.isPopupOpen(title, .{})) _ = ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    var name_buffer: [128:0]u8 = undefined;
    const scene_name = imgui.c_string.terminate(&name_buffer, std.fs.path.basename(self.scenePath())).ptr;
    // What is in front: the prefab over the scene, or the scene.
    var editing_buffer: [128:0]u8 = undefined;
    const editing_name = imgui.c_string.terminate(&editing_buffer, switch (self.editing()) {
        inline else => |document| document.findName(),
    }).ptr;
    // Everything with unsaved changes, named: the rig, the prefab over the scene, the scene.
    var unsaved_buffer: [384:0]u8 = undefined;
    const unsaved_names = self.describeUnsaved(&unsaved_buffer).ptr;
    switch (action) {
        .quit => {
            ig.text("Save the changes to %s before closing?", unsaved_names);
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
                switch (self.editing()) {
                    inline else => |document| try document.revert(),
                }
                closeConfirm(self);
            }
        },
        .open_prefab => |handle| {
            ig.text("Save the changes to %s before editing another prefab?", editing_name);
            ig.separator();
            const prefab = &self.prefab_document.?;
            if (ig.button("Save")) {
                try prefab.save();
                if (!prefab.history.isDirty()) {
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
            const prefab = &self.prefab_document.?;
            if (ig.button("Save")) {
                try prefab.save();
                if (!prefab.history.isDirty()) {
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
            ig.text("%s is built. Save the changes to %s before opening it?", name, unsaved_names);
            ig.separator();
            if (ig.button("Save")) {
                try self.saveAll();
                if (!self.hasUnsavedEdits()) {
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
            ig.text("Save the changes to %s before opening another project?", unsaved_names);
            ig.separator();
            if (ig.button("Save")) {
                try self.saveAll();
                if (!self.hasUnsavedEdits()) try openProjectConfirmed(self, path);
            }
            ig.sameLine();
            if (ig.button("Don't save")) try openProjectConfirmed(self, path);
        },
        .open => |path| {
            ig.text("Save the changes to %s before opening another scene?", scene_name);
            ig.separator();
            if (ig.button("Save")) {
                try saveScene(self);
                if (!self.isSceneDirty()) try openConfirmed(self, path);
            }
            ig.sameLine();
            if (ig.button("Don't save")) try openConfirmed(self, path);
        },
        // The rig's: asked only when it cannot be saved, so Save is not offered — the engine would
        // refuse it, and the status line says why.
        .revert_rig => {
            ig.text("Throw away the changes to the rig and read it again?");
            ig.separator();
            if (ig.button("Revert")) {
                if (self.rig) |rig| try rig.revert();
                closeConfirm(self);
            }
        },
        .close_rig => {
            ig.text("The rig has changes the engine would refuse, so they are not saved. Close it without them?");
            ig.separator();
            if (ig.button("Close without them")) {
                try self.closeRig(true);
                closeConfirm(self);
            }
        },
        .open_rig => |handle| {
            ig.text("The rig open has changes the engine would refuse, so they are not saved. Open the other without them?");
            ig.separator();
            if (ig.button("Open without them")) {
                try self.openRig(handle, true);
                closeConfirm(self);
            }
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

/// The scene being edited saved, whichever its kind.
fn saveScene(self: *Application) std.mem.Allocator.Error!void {
    switch (self.document) {
        inline else => |document| try document.save(),
    }
}

pub fn showStatusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    ig.textDisabled("%s", self.paths().name.ptr);
    var name_buffer: [128:0]u8 = undefined;
    const scene_name = imgui.c_string.terminate(&name_buffer, std.fs.path.basename(self.scenePath()));
    if (self.prefab_document) |*prefab| {
        var prefab_buffer: [128:0]u8 = undefined;
        const prefab_name = imgui.c_string.terminate(&prefab_buffer, prefab.findName());
        const modified: [*:0]const u8 = if (prefab.history.isDirty()) " *" else "";
        ig.text(icons.prefab ++ "  %s%s", prefab_name.ptr, modified);
        ig.textDisabled("over %s%s", scene_name.ptr, @as([*:0]const u8, if (self.isSceneDirty()) " *" else ""));
    } else {
        const modified: [*:0]const u8 = if (self.isSceneDirty()) " *" else "";
        const kind = if (self.document == .scene3d) icons.scene_3d else icons.scene_2d;
        ig.text("%s  %s%s", kind.ptr, scene_name.ptr, modified);
        const count = switch (self.document) {
            inline else => |document| document.scene.count(),
        };
        ig.textDisabled("%d %s", @as(c_int, @intCast(count)), Status.pluralize(count, "entity", "entities").ptr);
    }
    if (self.play.isPlaying()) {
        const state: [*:0]const u8 = if (self.play.paused) icons.pause ++ "  paused" else icons.play ++ "  playing";
        ig.textColored(theme.playing, "%s", state);
    }
    if (self.project.isBuilding()) ig.textColored(theme.playing, icons.busy ++ "  building");
    if (self.project.isGameRunning()) ig.textColored(theme.playing, icons.run ++ "  game running");
    var said: [Status.capacity:0]u8 = undefined;
    ig.textDisabled("%s", imgui.c_string.terminate(&said, self.status.message.text()).ptr);
}

test "every command is in a menu, once" {
    var seen = std.enums.EnumArray(Commands.Id, u32).initFill(0);
    for (menu_bar) |menu| for (menu.items) |item| switch (item) {
        .command, .prefab_command => |id| seen.getPtr(id).* += 1,
        // New… is offered inside Add to collection ▸.
        .collection_menus => seen.getPtr(.new_collection).* += 1,
        else => {},
    };
    for (std.enums.values(Commands.Id)) |id| {
        if (seen.get(id) != 1) std.debug.print("{t} is in {d} menus\n", .{ id, seen.get(id) });
        try std.testing.expectEqual(1, seen.get(id));
    }
}
