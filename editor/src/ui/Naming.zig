//! The dialog that asks for a name before something is made: a new scene, a new prefab, a prefab saved
//! from the selection. Enter or OK makes it, under the name typed; Escape or Cancel makes nothing.

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");

const icons = @import("icons.zig");
const theme = @import("theme.zig");

const ig = imgui.ig;

const Naming = @This();

/// What the name is for, while the dialog is up.
purpose: ?Purpose = null,
text: [64:0]u8 = @splat(0),

pub const Purpose = enum { new_scene, new_scene_3d, new_prefab, new_animator, save_as_prefab, new_collection };

const title = "Name##naming";

/// Ask for a name for `purpose`, `suggested` filled in and selected.
pub fn begin(self: *Naming, purpose: Purpose, suggested: []const u8) void {
    self.purpose = purpose;
    _ = imgui.c_string.terminate(&self.text, suggested);
}

pub fn show(self: *Naming, app: *Application) (Application.OpenSceneError || error{EmptyPrefab})!void {
    const purpose = self.purpose orelse return;
    if (!ig.isPopupOpen(title, .{})) _ = ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    ig.text("%s", @as([*:0]const u8, switch (purpose) {
        .new_scene => icons.scene ++ "  A new 2D scene, registered and opened",
        .new_scene_3d => icons.mesh ++ "  A new 3D scene, registered and opened",
        .new_prefab => icons.prefab ++ "  A new prefab, registered and opened to edit",
        .new_animator => icons.animation ++ "  A new animator, registered, for an entity's Animation to name",
        .save_as_prefab => icons.prefab ++ "  The selected entity and what is under it as a prefab, registered, the entity its instance",
        .new_collection => icons.collection ++ "  A new collection of the selected entities, its name a constant code finds them by",
    }));
    // What is under it stops being the scene's own: code naming those entities by the scene's names
    // will not build until it names them through the prefab.
    if (purpose == .save_as_prefab) if (app.scene2d()) |document| if (document.selection.primary) |primary| {
        const under = document.countEntitiesUnder(primary);
        if (under > 0) ig.textColored(theme.log_warning, "%d entities under it become the prefab's: code naming them by the scene's names will name them through the prefab.", @as(c_int, @intCast(under)));
    };
    if (ig.isWindowAppearing()) ig.setKeyboardFocusHere();
    ig.setNextItemWidth(24 * ig.getFontSize());
    const entered = ig.inputText("##name", &self.text[0], self.text.len + 1, .{ .enter_returns_true = true, .auto_select_all = true });
    ig.separator();
    const confirmed = ig.button("OK") or entered;
    ig.sameLine();
    const cancelled = ig.button("Cancel") or ig.isKeyPressed(.escape);
    if (!confirmed and !cancelled) return;
    self.purpose = null;
    ig.closeCurrentPopup();
    if (cancelled) return;
    const name = std.mem.sliceTo(&self.text, 0);
    switch (purpose) {
        .new_scene => try app.createScene(name, .scene),
        .new_scene_3d => try app.createScene(name, .scene3d),
        .new_prefab => try app.createPrefab(name),
        .new_animator => try app.createAnimator(name),
        .save_as_prefab => try app.saveAsPrefab(name),
        .new_collection => switch (app.editing()) {
            inline else => |document| try document.collectSelection(name),
        },
    }
}
