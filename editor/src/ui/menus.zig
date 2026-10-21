//! The menu bar, the toolbar, the status bar, the shortcuts and the confirm dialog.

const std = @import("std");
const imgui = @import("imgui_integration");
const options = @import("editor_options");
const Application = @import("../Application.zig");
const gizmo = @import("../scene_view/gizmo.zig");

const ig = imgui.ig;

pub fn menuBar(self: *Application) !void {
    try shortcuts(self);
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (ig.menuItemEx("Save", "Ctrl+S", false, true)) try self.document.save();
        if (ig.menuItemEx("Revert", null, false, self.document.history.dirty())) self.confirm = .revert;
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        const editing = !self.play.playing();
        const selected = self.document.selection.count() > 0;
        if (ig.menuItemEx("Undo", "Ctrl+Z", false, editing and self.document.history.canUndo())) try self.document.undo();
        if (ig.menuItemEx("Redo", "Ctrl+Shift+Z", false, editing and self.document.history.canRedo())) try self.document.redo();
        ig.separator();
        if (ig.menuItemEx("Cut", "Ctrl+X", false, editing and selected)) try self.document.cutSelection();
        if (ig.menuItemEx("Copy", "Ctrl+C", false, selected)) try self.document.copySelection();
        if (ig.menuItemEx("Paste", "Ctrl+V", false, editing)) try self.document.pasteClipboard();
        if (ig.menuItemEx("Duplicate", "Ctrl+D", false, editing and selected)) try self.document.duplicateSelection();
        if (ig.menuItemEx("Delete", "Del", false, editing and selected)) try self.document.deleteSelection();
        ig.separator();
        if (ig.menuItemEx("Select all", "Ctrl+A", false, editing)) try self.document.selectAll();
        if (ig.menuItemEx("Frame selection", "F", false, selected)) self.view.frameSelection(&self.document, &self.owned);
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        _ = ig.menuItemBoolPtr("Colliders", null, &self.view.show_colliders, true);
        _ = ig.menuItemBoolPtr("Lighting", "L", &self.view.show_lighting, true);
        _ = ig.menuItemBoolPtr("Grid", "G", &self.view.show_grid, true);
        _ = ig.menuItemBoolPtr("ImGui demo", null, &self.show_demo, true);
        ig.separator();
        if (ig.menuItem("Reset layout")) self.reset_layout = true;
    }
    if (ig.beginMenu("Play")) {
        defer ig.endMenu();
        const is_playing = self.play.playing();
        const paused = self.play.paused;
        if (ig.menuItemEx(if (is_playing) "Stop" else "Play", "F5", false, true)) self.togglePlay();
        if (ig.menuItemEx(if (paused) "Resume" else "Pause", "F6", false, is_playing)) self.play.togglePause();
        if (ig.menuItemEx("Step", "F10", false, paused)) self.play.step();
    }
}

/// Under the menu: play controls, and what the viewport shows.
pub fn toolbar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##toolbar", ig.getMainViewport().?, .up, ig.getFrameHeight() + 8, .{ .no_scrollbar = true, .no_saved_settings = true })) return;
    const is_playing = self.play.playing();
    const paused = self.play.paused;
    if (ig.button(if (is_playing) "Stop" else "Play")) self.togglePlay();
    ig.sameLine();
    ig.beginDisabled(!is_playing);
    if (ig.button(if (paused) "Resume" else "Pause")) self.play.togglePause();
    ig.sameLine();
    ig.beginDisabled(!paused);
    if (ig.button("Step")) self.play.step();
    ig.endDisabled();
    ig.endDisabled();
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    // The gizmo's handles; the current one is drawn pressed.
    inline for (.{ .{ "Move", "W", gizmo.Operation.translate }, .{ "Rotate", "E", gizmo.Operation.rotate }, .{ "Scale", "R", gizmo.Operation.scale } }) |tool| {
        if (modeButton(tool[0], self.view.gizmo_operation == tool[2])) self.view.gizmo_operation = tool[2];
        ig.setItemTooltip(tool[0] ++ " (" ++ tool[1] ++ ")");
        ig.sameLine();
    }
    _ = ig.checkbox("Local", &self.view.gizmo_local);
    ig.setItemTooltip("Move and turn along the entity's own axes rather than the world's");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Grid", &self.view.show_grid);
    ig.sameLine();
    _ = ig.checkbox("Snap", &self.view.snap);
    ig.setItemTooltip("Moves land on the grid, turns on 15 degrees, stretches on 0.25. Hold Ctrl or Cmd to do the opposite.");
    ig.sameLine();
    ig.setNextItemWidth(4 * ig.getFrameHeight());
    _ = ig.dragFloatEx("##step", &self.view.grid_step, 0.05, 0.05, 64, "step %.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("The grid's step in world units");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Colliders", &self.view.show_colliders);
    ig.sameLine();
    _ = ig.checkbox("Lighting", &self.view.show_lighting);
    ig.setItemTooltip("Light the edit view as the game will: the scene's environment and its lights (L)");
}

/// A toolbar button for a mode, drawn pressed while it is the current one.
fn modeButton(label: [:0]const u8, on: bool) bool {
    if (on) ig.pushStyleColorImVec4(.button, ig.getStyle().?.colors[@backingInt(ig.Col.button_active)]);
    defer if (on) ig.popStyleColor();
    return ig.button(label);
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
    ig.text("%s%s", std.fs.path.basename(options.scene_path).ptr, modified);
    ig.textDisabled("%d entities", @as(c_int, @intCast(self.document.scene.count())));
    if (self.play.playing()) {
        ig.textColored(.{ .x = 0.93, .y = 0.33, .z = 0.33, .w = 1 }, "%s", @as([*:0]const u8, if (self.play.paused) "paused" else "playing"));
    }
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.message.text().len], self.status.message.text());
    text[self.status.message.text().len] = 0;
    ig.textDisabled("%s", &text);
}

/// The editor's shortcuts, all routed globally — so they work whichever panel has focus — and all
/// below a focused text field, which keeps its own Ctrl+C, Ctrl+Z and Delete. Editing ones are off
/// while the game plays, when the keys are the game's; the play keys and Save always work.
fn shortcuts(self: *Application) !void {
    const global: ig.InputFlags = .{ .route_global = true };
    const ctrl = @backingInt(ig.Key.mod_ctrl);
    const shift = @backingInt(ig.Key.mod_shift);
    if (ig.shortcut(@backingInt(ig.Key.f5), global)) self.togglePlay();
    if (ig.shortcut(@backingInt(ig.Key.f6), global)) self.play.togglePause();
    if (ig.shortcut(@backingInt(ig.Key.f10), global)) self.play.step();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.s), global)) try self.document.save();
    if (self.play.playing()) return;
    // Nothing else while a field takes text: these are a text field's own keys — its undo, its
    // clipboard, its letters — and a focused field outranks a global route only if it is asked first.
    if (ig.getIO().?.want_text_input) return;
    if (ig.shortcut(ctrl | @backingInt(ig.Key.z), global)) try self.document.undo();
    if (ig.shortcut(ctrl | shift | @backingInt(ig.Key.z), global)) try self.document.redo();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.y), global)) try self.document.redo();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.c), global)) try self.document.copySelection();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.x), global)) try self.document.cutSelection();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.v), global)) try self.document.pasteClipboard();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.d), global)) try self.document.duplicateSelection();
    if (ig.shortcut(ctrl | @backingInt(ig.Key.a), global)) try self.document.selectAll();
    if (ig.shortcut(@backingInt(ig.Key.delete), global) or ig.shortcut(@backingInt(ig.Key.backspace), global)) try self.document.deleteSelection();
    if (ig.shortcut(@backingInt(ig.Key.f), global)) self.view.frameSelection(&self.document, &self.owned);
    if (ig.shortcut(@backingInt(ig.Key.w), global)) self.view.gizmo_operation = .translate;
    if (ig.shortcut(@backingInt(ig.Key.e), global)) self.view.gizmo_operation = .rotate;
    if (ig.shortcut(@backingInt(ig.Key.r), global)) self.view.gizmo_operation = .scale;
    if (ig.shortcut(@backingInt(ig.Key.g), global)) self.view.show_grid = !self.view.show_grid;
    if (ig.shortcut(@backingInt(ig.Key.l), global)) self.view.show_lighting = !self.view.show_lighting;
    if (ig.shortcut(@backingInt(ig.Key.b), global)) self.view.brush.painting = !self.view.brush.painting;
}
