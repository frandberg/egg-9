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
    _ = @import("play/PlaySession.zig");
    _ = @import("play/ServedScene.zig");
    _ = @import("panels/Inspector.zig");
}
