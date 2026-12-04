//! The editor's default arrangement of its windows, built with ImGui's DockBuilder — part of ImGui's
//! internal API, which the bindings put under `ig.internal`, with the viewport side bars beside it.
//!
//! **Built only when no saved layout exists** (`ensure`): the user's own arrangement, which ImGui keeps
//! in the editor's settings file, always wins. "Reset layout" rebuilds it on request.
//!
//! **The settings file is versioned by name** (`panels.layout_version`). A layout saved by an older
//! editor knows nothing of a window added since, which would then open floating wherever ImGui chose;
//! a new version starts from the default instead. The version is a hash of the panels, so it changes
//! by itself when one comes or goes.

const std = @import("std");
const application = @import("application");
const imgui = @import("imgui_integration");
const Application = @import("../Application.zig");
const panels = @import("panels.zig");
const settings_file = @import("../settings/file.zig");
const ig = imgui.ig;

const log = std.log.scoped(.editor);

/// The file the layout is kept in, named for the panels' `layout_version`, so a layout an editor with
/// other windows saved is never read back.
pub fn findLayoutFile(ctx: application.Context(Application.declaration)) std.mem.Allocator.Error!?[:0]u8 {
    var name: [64]u8 = undefined;
    return settings_file.findPath(ctx, std.fmt.bufPrint(&name, "editor-layout-{x:0>8}.ini", .{panels.layout_version}) catch unreachable);
}

/// The dockspace's id, fixed so the layout can be built before the dockspace is submitted each frame.
pub fn dockspaceId() ig.ID {
    return ig.getID("EditorDockSpace");
}

/// Build the default layout into the dockspace unless one was loaded from the settings file. Returns
/// whether it built one.
pub fn ensure(id: ig.ID, size: ig.Vec2) bool {
    if (ig.internal.dockBuilderGetNode(id) != null) return false;
    build(id, size);
    return true;
}

/// The default: three columns, and a row under the middle one — each panel where `panels` puts it.
/// Replaces whatever the dockspace held.
pub fn build(id: ig.ID, size: ig.Vec2) void {
    ig.internal.dockBuilderRemoveNode(id);
    _ = ig.internal.dockBuilderAddNodeEx(id, imgui.dockspace_node_flags);
    ig.internal.dockBuilderSetNodeSize(id, size);

    var center = id;
    var left: ig.ID = undefined;
    var right: ig.ID = undefined;
    var bottom: ig.ID = undefined;
    _ = ig.internal.dockBuilderSplitNode(center, .left, 0.18, &left, &center);
    _ = ig.internal.dockBuilderSplitNode(center, .right, 0.27, &right, &center);
    _ = ig.internal.dockBuilderSplitNode(center, .down, 0.26, &bottom, &center);

    for (std.enums.values(panels.Id)) |panel| {
        const node = switch (panels.panel(panel).slot) {
            .left => left,
            .right => right,
            .bottom => bottom,
            .center => center,
        };
        ig.internal.dockBuilderDockWindow(panels.title(panel), node);
    }
    ig.internal.dockBuilderFinish(id);
}
