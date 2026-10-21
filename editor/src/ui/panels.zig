//! The editor's panels, declared once: each one's title, where the default layout docks it, and
//! whether it can be closed. The default layout (`layout.build`), the View menu's Panels, the close
//! buttons and the layout file's version are all read from here, so a new panel is a file of its own,
//! an entry here and an arm in `Application.showPanel` — a 3D view, a timeline or a mixer alike.
//!
//! **A reversal.** Each panel's name was a constant in `layout.zig`, its docking a line in `build`,
//! its call a line in `Application.onRender`, and the layout file's version a number to bump by hand
//! whenever a panel came or went. No panel could be closed or brought back.

const std = @import("std");
const imgui = @import("imgui_integration");

const ig = imgui.ig;

pub const Id = enum {
    hierarchy,
    inspector,
    assets,
    log,
    viewport,
};

/// Where the default layout puts a panel: the three columns, and under the viewport.
pub const Slot = enum { left, right, bottom, centre };

pub const Panel = struct {
    /// Also ImGui's id for its window: what the layout file knows it by.
    title: [:0]const u8,
    slot: Slot,
    /// The viewport is the scene, and is never closed.
    closable: bool = true,
    /// In front of the others in its slot when the default layout is built.
    front: bool = false,
};

pub fn panel(id: Id) Panel {
    return switch (id) {
        .hierarchy => .{ .title = "Hierarchy", .slot = .left },
        .inspector => .{ .title = "Inspector", .slot = .right },
        // What an editing session reaches for, so in front of the log.
        .assets => .{ .title = "Assets", .slot = .bottom, .front = true },
        .log => .{ .title = "Log", .slot = .bottom },
        .viewport => .{ .title = "Viewport", .slot = .centre, .closable = false },
    };
}

pub fn title(id: Id) [:0]const u8 {
    return panel(id).title;
}

/// Which panels are shown.
pub const Open = std.EnumArray(Id, bool);

/// The layout file's version: a hash of every panel's title and slot. A layout saved by an editor with
/// other panels knows nothing of a new one, which would then float wherever ImGui put it; a new
/// version starts from the default instead. It was a number bumped by hand, which a new panel could
/// forget.
pub const layout_version: u32 = version: {
    var hasher = std.hash.Fnv1a_32.init();
    for (std.enums.values(Id)) |id| {
        hasher.update(panel(id).title);
        hasher.update(@tagName(panel(id).slot));
    }
    break :version hasher.final();
};

/// The View menu's Panels: a check per closable panel, toggling it. Returns whether one changed.
pub fn menu(open: *Open) bool {
    var changed = false;
    for (std.enums.values(Id)) |id| {
        const declared = panel(id);
        if (!declared.closable) continue;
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
