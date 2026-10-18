//! The editor's default arrangement of its windows, built with ImGui's DockBuilder — part of ImGui's
//! internal API, which the bindings put under `ig.internal`, with the viewport side bars beside it.
//!
//! **Built only when no saved layout exists** (`ensure`): the user's own arrangement, which ImGui keeps
//! in the editor's settings file, always wins. "Reset layout" rebuilds it on request.
//!
//! **The settings file is versioned by name** (`version`). A layout saved by an older editor knows
//! nothing of a window added since, which would then open floating wherever ImGui chose; bumping the
//! version starts from the default instead. Bump it whenever the default gains or loses a window.

const std = @import("std");
const application = @import("application");
const imgui = @import("imgui_integration");
const options = @import("editor_options");
const Application = @import("../Application.zig");
const ig = imgui.ig;

/// `log` is the Log window's name, below.
const editor_log = std.log.scoped(.editor);

pub const version = 3;

/// The file the layout is kept in — in the editor's settings directory, made if it is missing, and
/// named for `version`, so a layout an editor with other windows saved is never read back. `null`, with
/// a warning, when there is no such directory: the editor then works with the default layout every run
/// rather than writing somewhere arbitrary, like its working directory. Caller owns the path.
///
/// The layout's, beside its version: it was written out in the application, which knew the version
/// only by reaching in here for it.
pub fn findSettingsFile(ctx: application.Context(Application.declaration)) ?[:0]u8 {
    // The editor's own, per game: one shared by every game's editor mixed their layouts.
    const dir = ctx.userConfigDir(ctx.allocator, options.editor_name) catch |err| {
        editor_log.warn("no settings directory ({t}); the window layout will not be remembered", .{err});
        return null;
    };
    defer ctx.allocator.free(dir);
    std.Io.Dir.cwd().createDirPath(ctx.io, dir) catch |err| {
        editor_log.warn("cannot create {s} ({t}); the window layout will not be remembered", .{ dir, err });
        return null;
    };
    return std.fmt.allocPrintSentinel(ctx.allocator, "{s}/editor-layout-v{d}.ini", .{ dir, version }, 0) catch null;
}

// The windows' names, which are also ImGui's ids for them: what the layout docks, and play focuses.
pub const hierarchy = "Hierarchy";
pub const inspector = "Inspector";
pub const log = "Log";
pub const assets = "Assets";
pub const viewport = "Viewport";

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
    _ = ig.internal.dockBuilderAddNodeEx(id, imgui.dockspace_node_flags);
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
    ig.internal.dockBuilderDockWindow(assets, bottom);
    ig.internal.dockBuilderDockWindow(viewport, centre);
    ig.internal.dockBuilderFinish(id);
}
