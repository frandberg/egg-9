//! The menu bar, the toolbar, the status bar and the confirm dialog. What each item does, and when, is
//! its command's (`Commands`).

const std = @import("std");
const imgui = @import("imgui_integration");
const options = @import("editor_options");
const Application = @import("../Application.zig");
const panels = @import("panels.zig");
const icons = @import("icons.zig");
const theme = @import("theme.zig");

const ig = imgui.ig;

pub fn menuBar(self: *Application) void {
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    const commands = &self.commands;
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        inline for (.{ .save, .revert }) |id| commands.menuItem(id);
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        inline for (.{ .undo, .redo }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .cut, .copy, .paste, .duplicate, .delete }) |id| commands.menuItem(id);
        ig.separator();
        inline for (.{ .new_entity, .unparent }) |id| commands.menuItem(id);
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
        inline for (.{ .play, .pause, .step }) |id| commands.menuItem(id);
    }
}

/// Under the menu: play controls, the gizmo's handles, and what the viewport shows — each a command's
/// glyph, its name, key and purpose on hover, pressed while it is on.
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
    commands.iconButton(.command_palette);
}

fn separator() void {
    ig.textDisabled("|");
    ig.sameLine();
}

/// The answer to an action that would lose unsaved edits — closing the window, reverting the scene —
/// asked as a modal until the user gives one.
pub fn confirmDialog(self: *Application) !void {
    const action = self.confirm orelse return;
    const title = "Unsaved changes";
    if (!ig.isPopupOpen(title, .{})) ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    const scene_name = std.fs.path.basename(options.scene_path).ptr;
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
    }
    ig.sameLine();
    if (ig.button("Cancel")) closeConfirm(self);
}

fn closeConfirm(self: *Application) void {
    self.confirm = null;
    ig.closeCurrentPopup();
}

pub fn statusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    const modified: [*:0]const u8 = if (self.document.history.dirty()) " *" else "";
    ig.text(icons.scene ++ "  %s%s", std.fs.path.basename(options.scene_path).ptr, modified);
    ig.textDisabled("%d entities", @as(c_int, @intCast(self.document.scene.count())));
    if (self.play.playing()) {
        const state: [*:0]const u8 = if (self.play.paused) icons.pause ++ "  paused" else icons.play ++ "  playing";
        ig.textColored(theme.playing, "%s", state);
    }
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.message.text().len], self.status.message.text());
    text[self.status.message.text().len] = 0;
    ig.textDisabled("%s", &text);
}
