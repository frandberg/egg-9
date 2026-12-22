//! The dialog that asks for a name before something is made: a new scene, a new prefab, a prefab saved
//! from the selection. Enter or OK makes it, under the name typed; Escape or Cancel makes nothing.

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");

const icons = @import("icons.zig");
const theme = @import("theme.zig");
const Status = @import("Status.zig");

const ig = imgui.ig;

const Naming = @This();

/// What the name is for, while the dialog is up.
purpose: ?Purpose = null,
text: [64:0]u8 = @splat(0),

pub const Purpose = enum { new_scene_2d, new_scene_3d, new_prefab, new_animator, save_as_prefab, new_collection, new_rig, save_pose };

/// The dialog's title: what it makes. One popup whatever the purpose, its id after the `###`.
fn titleOf(purpose: Purpose) [:0]const u8 {
    return switch (purpose) {
        .new_scene_2d => "New 2D scene###naming",
        .new_scene_3d => "New 3D scene###naming",
        .new_prefab => "New prefab###naming",
        .new_animator => "New animator###naming",
        .save_as_prefab => "Save as prefab###naming",
        .new_collection => "New collection###naming",
        .new_rig => "New rig###naming",
        .save_pose => "Save pose###naming",
    };
}

/// Ask for a name for `purpose`, `suggested` filled in and selected.
pub fn begin(self: *Naming, purpose: Purpose, suggested: []const u8) void {
    self.purpose = purpose;
    _ = imgui.c_string.terminate(&self.text, suggested);
}

pub fn show(self: *Naming, app: *Application) (Application.OpenSceneError || error{PrefabEmpty})!void {
    const purpose = self.purpose orelse return;
    const title = titleOf(purpose);
    if (!ig.isPopupOpen(title, .{})) _ = ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    ig.text("%s", @as([*:0]const u8, switch (purpose) {
        .new_scene_2d => icons.scene_2d ++ "  A new 2D scene, registered and opened",
        .new_scene_3d => icons.scene_3d ++ "  A new 3D scene, registered and opened",
        .new_prefab => icons.prefab ++ "  A new prefab, registered and opened to edit",
        .new_animator => icons.animation ++ "  A new animator, registered, for an entity's Animation to name",
        .save_as_prefab => icons.prefab ++ "  The selected entity and what is under it as a prefab, registered, the entity its instance",
        .new_collection => icons.collection ++ "  A new collection of the selected entities, its name a constant code finds them by",
        .new_rig => icons.rig ++ "  A new rig, a small side-view skeleton in shapes to start from, registered and opened",
        .save_pose => icons.pose ++ "  The test pose kept by name beside the rig, to show again",
    }));
    // What is under it stops being the scene's own: code naming those entities by the scene's names
    // will not build until it names them through the prefab.
    if (purpose == .save_as_prefab) if (app.scene2d()) |document| if (document.selection.primary) |primary| {
        const under = document.countEntitiesUnder(primary);
        if (under > 0) ig.textColored(theme.log_warning, "%d %s under it %s the prefab's: code naming them by the scene's names will name them through the prefab.", @as(c_int, @intCast(under)), Status.pluralize(under, "entity", "entities").ptr, Status.pluralize(under, "becomes", "become").ptr);
    };
    if (ig.isWindowAppearing()) ig.setKeyboardFocusHere();
    ig.setNextItemWidth(24 * ig.getFontSize());
    const entered = ig.inputText("##name", &self.text[0], self.text.len + 1, .{ .enter_returns_true = true, .auto_select_all = true });
    ig.separator();
    const confirmed = ig.button("OK") or entered;
    ig.sameLine();
    const canceled = ig.button("Cancel") or ig.isKeyPressed(.escape);
    if (!confirmed and !canceled) return;
    self.purpose = null;
    ig.closeCurrentPopup();
    if (canceled) return;
    const name = std.mem.sliceTo(&self.text, 0);
    switch (purpose) {
        .new_scene_2d => try app.createScene(name, .scene2d),
        .new_scene_3d => try app.createScene(name, .scene3d),
        .new_prefab => try app.createPrefab(name),
        .new_animator => try app.createAnimator(name),
        .save_as_prefab => try app.saveAsPrefab(name),
        .new_collection => switch (app.editing()) {
            inline else => |document| try document.collectSelection(name),
        },
        .new_rig => try app.createRig(name),
        .save_pose => if (app.rig) |rig| try rig.savePose(name),
    }
}
