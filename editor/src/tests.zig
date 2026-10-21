//! The editor's tests: its own logic that needs no window and no device — the viewport's mappings and
//! input routing, selection, history, the clipboard, the registry index, sprite thumbnails, gizmo write-back, the grid, framing, drag payloads, tile edits, the scene served to a game it plays. A root of its own because the
//! editor's root module is a whole app, which a test binary cannot be.

test {
    _ = @import("document/Selection.zig");
    _ = @import("document/History.zig");
    _ = @import("document/clipboard.zig");
    _ = @import("assets/RegistryIndex.zig");
    _ = @import("panels/widgets.zig");
    _ = @import("scene_view/gizmo.zig");
    _ = @import("scene_view/grid.zig");
    _ = @import("scene_view/framing.zig");
    _ = @import("document/TileEdits.zig");
    _ = @import("scene_view/SceneDrawing.zig");
    _ = @import("document/tags.zig");
    _ = @import("document/instances.zig");
    _ = @import("document/parenting.zig");
    _ = @import("play/play_session.zig");
    _ = @import("play/ServedScene.zig");
    _ = @import("panels/Inspector.zig");
    _ = @import("assets/assets_overlay.zig");
    _ = @import("assets/SourceAssets.zig");
    _ = @import("assets/registering.zig");
    _ = @import("assets/unregistered.zig");
    _ = @import("document/Document.zig");
    _ = @import("panels/AssetBrowser.zig");
    _ = @import("panels/MetaDataForm.zig");
    _ = @import("panels/Log.zig");
    _ = @import("panels/Hierarchy.zig");
    _ = @import("panels/log_sink.zig");
    _ = @import("scene_view/SceneView.zig");
    _ = @import("ui/Status.zig");
    _ = @import("ui/layout.zig");
    _ = @import("ui/menus.zig");
    _ = @import("ui/icons.zig");
    _ = @import("ui/panels.zig");
    _ = @import("ui/Settings.zig");
    _ = @import("ui/Commands.zig");
    _ = @import("ui/Palette.zig");
    _ = @import("ui/payload_kinds.zig");
    _ = @import("ui/theme.zig");
    _ = @import("project/Project.zig");
    _ = @import("project/RecentProjects.zig");
    _ = @import("play/GameLibrary.zig");
    _ = @import("ui/recent.zig");
    _ = @import("project/Process.zig");
    _ = @import("ui/ProjectDialog.zig");
    _ = @import("Application.zig");
    _ = @import("root.zig");
}
