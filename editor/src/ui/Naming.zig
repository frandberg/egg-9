//! The dialog that asks for a name before something is made: a new scene, a prefab saved from the
//! selection. Enter or OK makes it, under the name typed; Escape or Cancel makes nothing.

const std = @import("std");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const icons = @import("icons.zig");

const ig = imgui.ig;

const Naming = @This();

/// What the name is for, while the dialog is up.
purpose: ?Purpose = null,
text: [64:0]u8 = @splat(0),

pub const Purpose = enum { new_scene, prefab };

const title = "Name##naming";

/// Ask for a name for `purpose`, `suggested` filled in and selected.
pub fn begin(self: *Naming, purpose: Purpose, suggested: []const u8) void {
    self.purpose = purpose;
    @memset(&self.text, 0);
    const length = @min(suggested.len, self.text.len);
    @memcpy(self.text[0..length], suggested[0..length]);
}

pub fn show(self: *Naming, app: *Application) !void {
    const purpose = self.purpose orelse return;
    if (!ig.isPopupOpen(title, .{})) ig.openPopup(title, .{});
    if (!ig.beginPopupModal(title, null, .{ .always_auto_resize = true, .no_saved_settings = true })) return;
    defer ig.endPopup();
    ig.text("%s", @as([*:0]const u8, switch (purpose) {
        .new_scene => icons.scene ++ "  A new scene, registered and opened",
        .prefab => icons.prefab ++ "  The selected entity as a prefab, registered, the entity its instance",
    }));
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
        .new_scene => try app.createScene(name),
        .prefab => try app.saveAsPrefab(name),
    }
}
