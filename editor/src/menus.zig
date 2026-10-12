//! The menu bar, the toolbar, the status bar, the shortcuts and the confirm dialog.

const std = @import("std");
const builtin = @import("builtin");
const engine = @import("egg-9");
const imgui = @import("imgui_integration");
const game = @import("game");
const options = @import("editor_options");
const Application = @import("Application.zig");
const Viewport = @import("Viewport.zig");
const theme = @import("theme.zig");
const layout = @import("layout.zig");
const program_log = @import("log.zig");
const clipboard = @import("clipboard.zig");
const Catalog = @import("Catalog.zig");
const Widgets = @import("widgets.zig").Widgets;
const handles = @import("handles.zig");
const payload = @import("payload.zig");
const TileEdits = @import("TileEdits.zig");
const grid = @import("grid.zig");
const playing = @import("play.zig");
const scene_view = @import("scene_view.zig");
const tiles = @import("tiles.zig");
const menus = @import("menus.zig");
const document = @import("document.zig");
const hierarchy_panel = @import("panels/hierarchy.zig");
const inspector_panel = @import("panels/inspector.zig");
const log_panel = @import("panels/log.zig");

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

pub fn menuBar(self: *Application) !void {
    try shortcuts(self);
    if (!ig.beginMainMenuBar()) return;
    defer ig.endMainMenuBar();
    if (ig.beginMenu("File")) {
        defer ig.endMenu();
        if (ig.menuItemEx("Save", "Ctrl+S", false, true)) try document.save(self);
        if (ig.menuItemEx("Revert", null, false, self.history.dirty())) self.confirm = .revert;
    }
    if (ig.beginMenu("Edit")) {
        defer ig.endMenu();
        const editing = self.play == null;
        const selected = self.selection.count() > 0;
        if (ig.menuItemEx("Undo", "Ctrl+Z", false, editing and self.history.canUndo())) try document.undo(self);
        if (ig.menuItemEx("Redo", "Ctrl+Shift+Z", false, editing and self.history.canRedo())) try document.redo(self);
        ig.separator();
        if (ig.menuItemEx("Cut", "Ctrl+X", false, editing and selected)) try document.cutSelection(self);
        if (ig.menuItemEx("Copy", "Ctrl+C", false, selected)) try document.copySelection(self);
        if (ig.menuItemEx("Paste", "Ctrl+V", false, editing)) try document.pasteClipboard(self);
        if (ig.menuItemEx("Duplicate", "Ctrl+D", false, editing and selected)) try document.duplicateSelection(self);
        if (ig.menuItemEx("Delete", "Del", false, editing and selected)) document.deleteSelection(self);
        ig.separator();
        if (ig.menuItemEx("Select all", "Ctrl+A", false, editing)) try document.selectAll(self);
        if (ig.menuItemEx("Frame selection", "F", false, selected)) scene_view.frameSelection(self);
    }
    if (ig.beginMenu("View")) {
        defer ig.endMenu();
        _ = ig.menuItemBoolPtr("Colliders", null, &self.show_colliders, true);
        _ = ig.menuItemBoolPtr("Grid", "G", &self.show_grid, true);
        _ = ig.menuItemBoolPtr("ImGui demo", null, &self.show_demo, true);
        ig.separator();
        if (ig.menuItem("Reset layout")) self.reset_layout = true;
    }
    if (ig.beginMenu("Play")) {
        defer ig.endMenu();
        const is_playing = self.play != null;
        const paused = if (self.play) |play| play.paused else false;
        if (ig.menuItemEx(if (is_playing) "Stop" else "Play", "F5", false, true)) playing.togglePlay(self);
        if (ig.menuItemEx(if (paused) "Resume" else "Pause", "F6", false, is_playing)) playing.togglePause(self);
        if (ig.menuItemEx("Step", "F10", false, paused)) playing.stepOnce(self);
    }
}

/// Under the menu: play controls, and what the viewport shows.
pub fn toolbar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##toolbar", ig.getMainViewport().?, .up, ig.getFrameHeight() + 8, .{ .no_scrollbar = true, .no_saved_settings = true })) return;
    const is_playing = self.play != null;
    const paused = if (self.play) |play| play.paused else false;
    if (ig.button(if (is_playing) "Stop" else "Play")) playing.togglePlay(self);
    ig.sameLine();
    ig.beginDisabled(!is_playing);
    if (ig.button(if (paused) "Resume" else "Pause")) playing.togglePause(self);
    ig.sameLine();
    ig.beginDisabled(!paused);
    if (ig.button("Step")) playing.stepOnce(self);
    ig.endDisabled();
    ig.endDisabled();
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    // The gizmo's handles; the current one is drawn pressed.
    inline for (.{ .{ "Move", "W", handles.Operation.translate }, .{ "Rotate", "E", handles.Operation.rotate }, .{ "Scale", "R", handles.Operation.scale } }) |tool| {
        if (modeButton(tool[0], self.gizmo_operation == tool[2])) self.gizmo_operation = tool[2];
        ig.setItemTooltip(tool[0] ++ " (" ++ tool[1] ++ ")");
        ig.sameLine();
    }
    _ = ig.checkbox("Local", &self.gizmo_local);
    ig.setItemTooltip("Move and turn along the entity's own axes rather than the world's");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Grid", &self.show_grid);
    ig.sameLine();
    _ = ig.checkbox("Snap", &self.snap);
    ig.setItemTooltip("Moves land on the grid, turns on 15 degrees, stretches on 0.25. Hold Ctrl or Cmd to do the opposite.");
    ig.sameLine();
    ig.setNextItemWidth(4 * ig.getFrameHeight());
    _ = ig.dragFloatEx("##step", &self.grid_step, 0.05, 0.05, 64, "step %.2f", .{ .clamp_on_input = true });
    ig.setItemTooltip("The grid's step in world units");
    ig.sameLine();
    ig.textDisabled("|");
    ig.sameLine();
    _ = ig.checkbox("Colliders", &self.show_colliders);
}

/// A toolbar button for a mode, drawn pressed while it is the current one.
pub fn modeButton(label: [:0]const u8, on: bool) bool {
    if (on) ig.pushStyleColorImVec4(.button, ig.getStyle().?.colors[@intFromEnum(ig.Col.button_active)]);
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
                try document.save(self);
                // A failed save keeps the editor open, with the reason in the status bar and the log.
                if (!self.history.dirty()) self.runtime_ctx.quit();
                closeConfirm(self);
            }
            ig.sameLine();
            if (ig.button("Don't save")) {
                self.runtime_ctx.quit();
                closeConfirm(self);
            }
        },
        .revert => {
            ig.text("Throw away the changes to %s and reload it?", scene_name);
            ig.separator();
            if (ig.button("Revert")) {
                try document.revert(self);
                closeConfirm(self);
            }
        },
    }
    ig.sameLine();
    if (ig.button("Cancel")) closeConfirm(self);
}

pub fn closeConfirm(self: *Application) void {
    self.confirm = null;
    ig.closeCurrentPopup();
}

pub fn statusBar(self: *Application) void {
    defer ig.end();
    if (!ig.internal.beginViewportSideBar("##status", ig.getMainViewport().?, .down, ig.getFrameHeight(), .{ .no_scrollbar = true, .no_saved_settings = true, .menu_bar = true })) return;
    if (!ig.beginMenuBar()) return;
    defer ig.endMenuBar();
    const modified: [*:0]const u8 = if (self.history.dirty()) " *" else "";
    ig.text("%s%s", std.fs.path.basename(options.scene_path).ptr, modified);
    ig.textDisabled("%d entities", @as(c_int, @intCast(self.scene.count())));
    if (self.play) |play| {
        ig.textColored(.{ .x = 0.93, .y = 0.33, .z = 0.33, .w = 1 }, "%s", @as([*:0]const u8, if (play.paused) "paused" else "playing"));
    }
    var text: [161]u8 = undefined;
    @memcpy(text[0..self.status.text().len], self.status.text());
    text[self.status.text().len] = 0;
    ig.textDisabled("%s", &text);
}

/// The editor's shortcuts, all routed globally — so they work whichever panel has focus — and all
/// below a focused text field, which keeps its own Ctrl+C, Ctrl+Z and Delete. Editing ones are off
/// while the game plays, when the keys are the game's; the play keys and Save always work.
pub fn shortcuts(self: *Application) !void {
    const global: ig.InputFlags = .{ .route_global = true };
    const ctrl = @intFromEnum(ig.Key.mod_ctrl);
    const shift = @intFromEnum(ig.Key.mod_shift);
    if (ig.shortcut(@intFromEnum(ig.Key.f5), global)) playing.togglePlay(self);
    if (ig.shortcut(@intFromEnum(ig.Key.f6), global)) playing.togglePause(self);
    if (ig.shortcut(@intFromEnum(ig.Key.f10), global)) playing.stepOnce(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.s), global)) try document.save(self);
    if (self.play != null) return;
    // Nothing else while a field takes text: these are a text field's own keys — its undo, its
    // clipboard, its letters — and a focused field outranks a global route only if it is asked first.
    if (ig.getIO().?.want_text_input) return;
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.z), global)) try document.undo(self);
    if (ig.shortcut(ctrl | shift | @intFromEnum(ig.Key.z), global)) try document.redo(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.y), global)) try document.redo(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.c), global)) try document.copySelection(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.x), global)) try document.cutSelection(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.v), global)) try document.pasteClipboard(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.d), global)) try document.duplicateSelection(self);
    if (ig.shortcut(ctrl | @intFromEnum(ig.Key.a), global)) try document.selectAll(self);
    if (ig.shortcut(@intFromEnum(ig.Key.delete), global) or ig.shortcut(@intFromEnum(ig.Key.backspace), global)) document.deleteSelection(self);
    if (ig.shortcut(@intFromEnum(ig.Key.f), global)) scene_view.frameSelection(self);
    if (ig.shortcut(@intFromEnum(ig.Key.w), global)) self.gizmo_operation = .translate;
    if (ig.shortcut(@intFromEnum(ig.Key.e), global)) self.gizmo_operation = .rotate;
    if (ig.shortcut(@intFromEnum(ig.Key.r), global)) self.gizmo_operation = .scale;
    if (ig.shortcut(@intFromEnum(ig.Key.g), global)) self.show_grid = !self.show_grid;
    if (ig.shortcut(@intFromEnum(ig.Key.b), global)) self.brush.painting = !self.brush.painting;
}
