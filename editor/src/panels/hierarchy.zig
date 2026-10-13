//! The Hierarchy panel: every entity, by name, and the selection.

const std = @import("std");
const imgui = @import("imgui_integration");
const components = @import("../components.zig");
const Document = @import("../document/Document.zig");
const layout = @import("../layout.zig");

const ig = imgui.ig;

pub fn show(document: *Document) !void {
    defer ig.end();
    if (!ig.begin(layout.hierarchy, null, .{})) return;

    const allocator = document.allocator;
    if (ig.button("New")) {
        try document.selection.set(allocator, try document.scene.create(document.prng.random(), .{}));
    }
    ig.sameLine();
    ig.beginDisabled(document.selection.count() == 0);
    if (ig.button("Duplicate")) try document.duplicateSelection();
    ig.endDisabled();
    ig.sameLine();
    ig.beginDisabled(document.selection.count() == 0);
    if (ig.button("Delete")) document.deleteSelection();
    ig.endDisabled();
    ig.separator();

    const io = ig.getIO().?;

    for (document.scene.uuids()) |uuid| {
        var label: [96]u8 = undefined;
        // The name reads; the uuid after `##` keeps each row's ImGui id unique and stable. Unnamed
        // entities show their uuid.
        const name: ?[]const u8 = if (components.name) |c| (if (document.scene.get(uuid, c)) |n| n.text() else null) else null;
        const text = (if (name) |n|
            std.fmt.bufPrintSentinel(&label, "{s}##{f}", .{ n, uuid }, 0)
        else
            std.fmt.bufPrintSentinel(&label, "{f}", .{uuid}, 0)) catch continue;
        if (ig.selectableEx(text, document.selection.contains(uuid), .{}, .{ .x = 0, .y = 0 })) {
            // As in any list: Ctrl (Cmd on a Mac) toggles one, Shift selects the range from the last pick.
            if (io.key_ctrl or io.key_super) {
                try document.selection.toggle(allocator, uuid);
            } else if (io.key_shift) {
                try document.selection.selectRange(allocator, document.scene.uuids(), uuid);
            } else try document.selection.set(allocator, uuid);
        }
    }
}
