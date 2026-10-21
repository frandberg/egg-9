//! The Hierarchy panel: every entity, by name, and the selection.

const std = @import("std");
const imgui = @import("imgui_integration");
const Document = @import("../document/Document.zig");
const panels = @import("../ui/panels.zig");
const Commands = @import("../ui/Commands.zig");

const ig = imgui.ig;

pub fn show(document: *Document, commands: *Commands, open: *bool) !void {
    defer ig.end();
    if (!ig.begin(panels.title(.hierarchy), open, .{})) return;

    const allocator = document.allocator;
    inline for (.{ .new_entity, .duplicate, .delete }) |id| {
        commands.button(id);
        ig.sameLine();
    }
    ig.newLine();
    ig.separator();

    const io = ig.getIO().?;

    for (document.scene.uuids()) |uuid| {
        var label: [96]u8 = undefined;
        // The tag reads; the uuid after `##` keeps each row's ImGui id unique and stable. Untagged
        // entities show their uuid.
        const tag: ?[]const u8 = if (document.scene.get(uuid, .tag)) |t| t.text() else null;
        const text = (if (tag) |n|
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
