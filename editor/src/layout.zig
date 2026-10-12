//! The editor's default arrangement of its windows, built with ImGui's DockBuilder — part of ImGui's
//! internal API, which the bindings put under `ig.internal`, with the viewport side bars beside it.
//!
//! **Built only when no saved layout exists** (`ensure`): the user's own arrangement, which ImGui keeps
//! in the editor's settings file, always wins. "Reset layout" rebuilds it on request.
//!
//! **The settings file is versioned by name** (`version`). A layout saved by an older editor knows
//! nothing of a window added since, which would then open floating wherever ImGui chose; bumping the
//! version starts from the default instead. Bump it whenever the default gains or loses a window.

const imgui = @import("imgui_integration");
const ig = imgui.ig;
const Viewport = @import("Viewport.zig");
const AssetBrowser = @import("AssetBrowser.zig");

pub const version = 3;

pub const hierarchy = "Hierarchy";
pub const inspector = "Inspector";
pub const log = "Log";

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

/// The default: the hierarchy on the left, the viewport in the middle with the assets and the log
/// tabbed under it, the inspector on the right. Replaces whatever the dockspace held.
pub fn build(id: ig.ID, size: ig.Vec2) void {
    ig.internal.dockBuilderRemoveNode(id);
    // `ImGuiDockNodeFlags_DockSpace` is one of the private flags the bindings' `DockNodeFlags` stops
    // short of: a node made by DockBuilder must say it is a dockspace, or ImGui treats it as a floating
    // dock node and the dockspace submitted over it later does not adopt it.
    _ = ig.internal.dockBuilderAddNodeEx(id, @bitCast(@as(c_int, 1 << 10)));
    ig.internal.dockBuilderSetNodeSize(id, size);

    var centre = id;
    var left: ig.ID = undefined;
    var right: ig.ID = undefined;
    var bottom: ig.ID = undefined;
    _ = ig.internal.dockBuilderSplitNode(centre, .left, 0.18, &left, &centre);
    _ = ig.internal.dockBuilderSplitNode(centre, .right, 0.27, &right, &centre);
    _ = ig.internal.dockBuilderSplitNode(centre, .down, 0.26, &bottom, &centre);

    ig.internal.dockBuilderDockWindow(hierarchy, left);
    ig.internal.dockBuilderDockWindow(inspector, right);
    // The assets go in front of the log — they are what an editing session reaches for — but docking
    // order does not decide that (the log came out in front either way), so the editor focuses the
    // assets once the layout exists (`Application.front_assets`).
    ig.internal.dockBuilderDockWindow(log, bottom);
    ig.internal.dockBuilderDockWindow(AssetBrowser.window_name, bottom);
    ig.internal.dockBuilderDockWindow(Viewport.window_name, centre);
    ig.internal.dockBuilderFinish(id);
}
