//! The editor's tests: its own logic that needs no window and no device — the viewport's mappings and
//! input routing, selection, history, the clipboard, the asset catalog, sprite thumbnails, gizmo write-back, the grid, drag payloads and tile edits. A root of its own because the
//! editor's root module is a whole app, which a test binary cannot be.

test {
    _ = @import("Viewport.zig");
    _ = @import("LogBuffer.zig");
    _ = @import("Selection.zig");
    _ = @import("History.zig");
    _ = @import("clipboard.zig");
    _ = @import("Catalog.zig");
    _ = @import("widgets.zig");
    _ = @import("handles.zig");
    _ = @import("grid.zig");
    _ = @import("payload.zig");
    _ = @import("TileEdits.zig");
    _ = @import("SceneDrawing.zig");
    _ = @import("components.zig");
    _ = @import("PlaySession.zig");
    _ = @import("panels/inspector.zig");
}
