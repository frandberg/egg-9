//! The editor's tests: every file of the editor, so its logic that needs no window and no device —
//! selection, history, the clipboard, tags, parents, the gizmo's write-back, the grid, framing,
//! picking, tile edits, the assets it serves, the play session, the commands — is tested. A root of its
//! own because the editor's root module is a whole app, which a test binary cannot be.

test {
    _ = @import("document/Selection.zig");
    _ = @import("document/history.zig");
    _ = @import("document/clipboard.zig");
    _ = @import("assets/RegistryIndex.zig");
    _ = @import("panels/widgets.zig");
    _ = @import("scene_view2d/gizmo.zig");
    _ = @import("scene_view2d/grid.zig");
    _ = @import("scene_view2d/framing.zig");
    _ = @import("scene_view2d/Brush.zig");
    _ = @import("document/TileEdits.zig");
    _ = @import("document/AnimatorEdits.zig");
    _ = @import("scene_view2d/SceneDrawing2D.zig");
    _ = @import("document/tags.zig");
    _ = @import("document/instances.zig");
    _ = @import("document/Authoring.zig");
    _ = @import("document/fitting.zig");
    _ = @import("document/parenting.zig");
    _ = @import("play/play_session.zig");
    _ = @import("play/ServedScene.zig");
    _ = @import("play/GameLibraries.zig");
    _ = @import("panels/Inspector.zig");
    _ = @import("panels/inspector2d.zig");
    _ = @import("panels/inspector3d.zig");
    _ = @import("panels/game_components.zig");
    _ = @import("panels/ScenePanel.zig");
    _ = @import("assets/assets_overlay.zig");
    _ = @import("assets/SourceAssets.zig");
    _ = @import("assets/registering.zig");
    _ = @import("assets/unregistered.zig");
    _ = @import("document/document.zig");
    _ = @import("document/Parts2D.zig");
    _ = @import("document/Parts3D.zig");
    _ = @import("panels/AssetBrowser.zig");
    _ = @import("panels/SoundPreview.zig");
    _ = @import("panels/MetaDataForm.zig");
    _ = @import("panels/Log.zig");
    _ = @import("panels/Hierarchy.zig");
    _ = @import("panels/log_sink.zig");
    _ = @import("scene_view2d/SceneView2D.zig");
    _ = @import("scene_view3d/SceneView3D.zig");
    _ = @import("scene_view3d/SceneDrawing3D.zig");
    _ = @import("scene_view3d/overlays.zig");
    _ = @import("scene_view3d/framing.zig");
    _ = @import("scene_view3d/MeshTriangles.zig");
    _ = @import("scene_view3d/picking.zig");
    _ = @import("scene_view3d/gizmo.zig");
    _ = @import("ui/Status.zig");
    _ = @import("ui/layout.zig");
    _ = @import("ui/menus.zig");
    _ = @import("ui/icons.zig");
    _ = @import("ui/panels.zig");
    _ = @import("settings/Settings.zig");
    _ = @import("ui/Commands.zig");
    _ = @import("ui/Palette.zig");
    _ = @import("ui/payload_kinds.zig");
    _ = @import("ui/theme.zig");
    _ = @import("project/Project.zig");
    _ = @import("settings/RecentProjects.zig");
    _ = @import("play/GameLibrary.zig");
    _ = @import("settings/Recent.zig");
    _ = @import("settings/file.zig");
    _ = @import("ui/Naming.zig");
    _ = @import("ui/welcome.zig");
    _ = @import("project/Process.zig");
    _ = @import("project/tools.zig");
    _ = @import("cli.zig");
    _ = @import("ui/ProjectDialog.zig");
    _ = @import("Application.zig");
    _ = @import("root.zig");
}
