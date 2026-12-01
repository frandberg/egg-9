//! Add to collection ▸ and Remove from collection ▸: the scene's collections, each chosen adding the
//! selection to it or taking the selection out, and New… (`Commands.Id.new_collection`) — in the Edit
//! menu and in the Hierarchy's menu, drawn here once. Offered as `new_collection` is: a selection of
//! the scene's own entities, while the game does not play.
//!
//! A choice edits the document as the inspector does, inside the frame's history session, so it is one
//! undo step.

const std = @import("std");
const imgui = @import("imgui_integration");
const document_file = @import("../document/document.zig");
const Format = @import("asset").scene.Format;
const Commands = @import("Commands.zig");
const icons = @import("icons.zig");

const ig = imgui.ig;

pub fn show(comptime format: Format, commands: *Commands, document: *document_file.Document(format)) std.mem.Allocator.Error!void {
    const offered = commands.isEnabled(.new_collection);
    const collections = &document.collections;
    if (ig.beginMenuEx(icons.collection ++ "  Add to collection", offered)) {
        defer ig.endMenu();
        for (collections.list.items, 0..) |collection, index| {
            var label: [72:0]u8 = undefined;
            if (ig.menuItem(imgui.c_string.terminate(&label, collection.name.text()))) try document.addSelectionTo(index);
        }
        if (collections.list.items.len > 0) ig.separator();
        commands.menuItem(.new_collection);
    }
    // Only the collections a selected entity is in.
    var holding = false;
    for (0..collections.list.items.len) |index| {
        for (document.selection.uuids()) |uuid| if (collections.has(index, uuid)) {
            holding = true;
        };
    }
    if (ig.beginMenuEx("Remove from collection", offered and holding)) {
        defer ig.endMenu();
        for (collections.list.items, 0..) |collection, index| {
            var held = false;
            for (document.selection.uuids()) |uuid| if (collections.has(index, uuid)) {
                held = true;
            };
            if (!held) continue;
            var label: [72:0]u8 = undefined;
            if (ig.menuItem(imgui.c_string.terminate(&label, collection.name.text()))) document.removeSelectionFrom(index);
        }
    }
}
