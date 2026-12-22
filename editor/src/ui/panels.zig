//! The editor's panels, declared once: each one's title, where the default layout docks it, and
//! whether it can be closed. The default layout (`layout.build`), the View menu's Panels, the close
//! buttons and the layout file's version are all read from here, so a new panel is a file of its own,
//! an entry here and an arm in `Application.showPanel` — a 3D view, a timeline or a mixer alike.

const std = @import("std");
const imgui = @import("imgui_integration");

const ig = imgui.ig;

pub const Id = enum {
    hierarchy,
    inspector,
    assets,
    log,
    viewport,
    rig,
};

/// Where the default layout puts a panel: the three columns, and under the viewport.
pub const Slot = enum { left, right, bottom, center };

pub const Panel = struct {
    /// Also ImGui's id for its window: what the layout file knows it by.
    title: [:0]const u8,
    slot: Slot,
    /// The viewport is the scene, and is never closed.
    closable: bool = true,
    /// In front of the others in its slot when the default layout is built.
    front: bool = false,
    /// Shown only while a rig is open (`Application.rig`), and closed with it: not in the View menu.
    rig: bool = false,
    /// The document it shows or edits, whose focus brings that document in front (`followFocus`):
    /// the scene's panels, or the rig's; `null` for one of neither, the Assets or the Log.
    document: ?Document = null,
};

/// Which document a panel is about.
pub const Document = enum { scene, rig };

/// Whether the rig is in front after `focused` took the focus, given whether it was: a panel of a
/// document brings that document in front, and one of neither — the Assets, the Log — leaves it.
/// What Save, Undo and Delete act on (`Commands`). Menus, popups and the palette are no panel, so
/// opening one never changes it.
pub fn followFocus(rig_front: bool, focused: Id) bool {
    return switch (panel(focused).document orelse return rig_front) {
        .scene => false,
        .rig => true,
    };
}

pub fn panel(id: Id) Panel {
    return switch (id) {
        .hierarchy => .{ .title = "Hierarchy", .slot = .left, .document = .scene },
        .inspector => .{ .title = "Inspector", .slot = .right, .document = .scene },
        // What an editing session reaches for, so in front of the log.
        .assets => .{ .title = "Assets", .slot = .bottom, .front = true },
        .log => .{ .title = "Log", .slot = .bottom },
        .viewport => .{ .title = "Viewport", .slot = .center, .closable = false, .document = .scene },
        // A rig document, in a tab beside the scene's.
        .rig => .{ .title = "Rig", .slot = .center, .rig = true, .document = .rig },
    };
}

pub fn title(id: Id) [:0]const u8 {
    return panel(id).title;
}

/// Which panels are shown.
pub const Open = std.EnumArray(Id, bool);

/// The layout file's version: a hash of every panel's title and slot. A layout saved by an editor with
/// other panels knows nothing of a new one, which would then float wherever ImGui put it; a new
/// version starts from the default instead. Computed, so no new panel can forget to change it.
pub const layout_version: u32 = version: {
    var hasher = std.hash.Fnv1a_32.init();
    for (std.enums.values(Id)) |id| {
        hasher.update(panel(id).title);
        hasher.update(@tagName(panel(id).slot));
    }
    break :version hasher.final();
};

/// The View menu's Panels: a check per closable panel, toggling it. Returns whether one changed.
pub fn showMenu(open: *Open) bool {
    var changed = false;
    for (std.enums.values(Id)) |id| {
        const declared = panel(id);
        if (!declared.closable or declared.rig) continue;
        if (ig.menuItemBoolPtr(declared.title, null, open.getPtr(id), true)) changed = true;
    }
    return changed;
}

test "every panel's title is its own, since it is the window's id" {
    const values = std.enums.values(Id);
    for (values, 0..) |a, i| for (values[i + 1 ..]) |b| {
        try std.testing.expect(!std.mem.eql(u8, title(a), title(b)));
    };
}

test "the document in front follows the panel of a document that took the focus, and nothing else" {
    try std.testing.expect(followFocus(false, .rig));
    try std.testing.expect(!followFocus(true, .viewport));
    try std.testing.expect(!followFocus(true, .hierarchy));
    try std.testing.expect(!followFocus(true, .inspector));
    // The Assets and the Log are neither document's: the rig stays in front while one is used.
    try std.testing.expect(followFocus(true, .assets));
    try std.testing.expect(followFocus(true, .log));
    try std.testing.expect(!followFocus(false, .log));
}
