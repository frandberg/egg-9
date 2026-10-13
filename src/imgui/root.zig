//! Dear ImGui on egg-9: `Gui` for an app, and the raw C API as `c` for building UI with it.
//!
//! An `*_integration` module in the naming rule's sense: it bridges two concrete things — ImGui and
//! the engine's interfaces — and belongs to neither. Built on `core` and `egg-9` only, so it runs on
//! any backend the engine runs on. See `src/imgui/CLAUDE.md`.

/// Dear ImGui's API as Zig (`begin`, `text`, typed flags and enums), from `dear_imgui_zig`: generated
/// from dear_bindings' metadata at build time, so it tracks ImGui without hand-written wrappers. UI
/// is built with this directly.
pub const ig = @import("dear_imgui");
pub const Gui = @import("Gui.zig");
pub const Platform = @import("Platform.zig");
pub const Renderer = @import("Renderer.zig");
/// Edit any plain-data value with widgets chosen by reflection — an authored entity, a settings
/// struct. See its header for the vocabulary it shares with the scene serializer.
pub const inspector = @import("inspector.zig");
/// Move, turn and scale handles over a view, from ImGuizmo. See `gizmo/gizmo.zig`.
pub const gizmo = @import("gizmo/gizmo.zig");
/// A scene shown in a dockable window: its offscreen target and the mappings through its image.
pub const Viewport = @import("Viewport.zig");
/// Typed drag-and-drop values. See `payload.zig`.
pub const payload = @import("payload.zig");

/// `ImGuiDockNodeFlags_DockSpace`, one of the private flags the bindings' `DockNodeFlags` stops short
/// of: a node made by DockBuilder must carry it, or ImGui treats it as a floating dock node and the
/// dockspace submitted over it later does not adopt it. Named here so a layout says what it means
/// rather than `1 << 10`.
pub const dockspace_node_flags: ig.DockNodeFlags = @bitCast(@as(c_int, 1 << 10));

test {
    _ = @import("Gui.zig");
    _ = @import("Platform.zig");
    _ = @import("Renderer.zig");
    _ = @import("inspector.zig");
    _ = @import("gizmo/gizmo.zig");
    _ = @import("Viewport.zig");
    _ = @import("payload.zig");
}
