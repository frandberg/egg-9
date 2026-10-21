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
const ig = imgui.ig;

const log = std.log.scoped(.editor);

/// The file the layout is kept in, named for the panels' `layout_version`, so a layout an editor with
/// other windows saved is never read back.
pub fn findLayoutFile(ctx: application.Context(Application.declaration)) ?[:0]u8 {
    var name: [64]u8 = undefined;
    return findSettingsPath(ctx, std.fmt.bufPrint(&name, "editor-layout-{x:0>8}.ini", .{panels.layout_version}) catch unreachable);
}

/// `file_name` in the editor's settings directory, made if it is missing. `null`, with a warning, when
/// there is no such directory: the editor then remembers nothing between runs rather than writing
/// somewhere arbitrary, like its working directory. Caller owns the path.
pub fn findSettingsPath(ctx: application.Context(Application.declaration), file_name: []const u8) ?[:0]u8 {
    return findPathIn(ctx, editor_name, file_name);
}

/// The editor's name: its window's title and its settings directory, whatever project it has open.
pub const editor_name = "egg-9 Editor";

/// `file_name` in the settings directory every project's editor shares — what is not one project's,
/// as the projects opened last. As `findSettingsPath`.
pub fn findSharedSettingsPath(ctx: application.Context(Application.declaration), file_name: []const u8) ?[:0]u8 {
    return findPathIn(ctx, "egg-9", file_name);
}

fn findPathIn(ctx: application.Context(Application.declaration), app: []const u8, file_name: []const u8) ?[:0]u8 {
    const dir = ctx.userConfigDir(ctx.allocator, app) catch |err| {
        log.warn("no settings directory ({t}); nothing will be remembered between runs", .{err});
        return null;
    };
    defer ctx.allocator.free(dir);
    std.Io.Dir.cwd().createDirPath(ctx.io, dir) catch |err| {
        log.warn("cannot create {s} ({t}); nothing will be remembered between runs", .{ dir, err });
        return null;
    };
    return std.fmt.allocPrintSentinel(ctx.allocator, "{s}/{s}", .{ dir, file_name }, 0) catch null;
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

    var centre = id;
    var left: ig.ID = undefined;
    var right: ig.ID = undefined;
    var bottom: ig.ID = undefined;
    _ = ig.internal.dockBuilderSplitNode(centre, .left, 0.18, &left, &centre);
    _ = ig.internal.dockBuilderSplitNode(centre, .right, 0.27, &right, &centre);
    _ = ig.internal.dockBuilderSplitNode(centre, .down, 0.26, &bottom, &centre);

    for (std.enums.values(panels.Id)) |panel| {
        const node = switch (panels.panel(panel).slot) {
            .left => left,
            .right => right,
            .bottom => bottom,
            .centre => centre,
        };
        ig.internal.dockBuilderDockWindow(panels.title(panel), node);
    }
    ig.internal.dockBuilderFinish(id);
}
