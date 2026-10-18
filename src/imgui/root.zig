//! Dear ImGui on egg-9: `Gui` for an app, and the raw C API as `c` for building UI with it.
//!
//! An `*_integration` module in the naming rule's sense: it bridges two concrete things — ImGui and
//! the engine's interfaces — and belongs to neither. Built on `core` and `egg-9` only, so it runs on
//! any backend the engine runs on. See `src/imgui/CLAUDE.md`.

/// Dear ImGui's API as Zig (`begin`, `text`, typed flags and enums), from `dear_imgui_zig`: generated
/// from dear_bindings' metadata at build time, so it tracks ImGui without hand-written wrappers. UI
/// is built with this directly.
pub const ig = @import("dear_imgui");
/// What an app makes: ImGui's context on a canvas, with its two parts, `Platform` and `Renderer`.
pub const Gui = @import("Gui.zig");
pub const Platform = @import("gui/Platform.zig");
pub const Renderer = @import("gui/Renderer.zig");
/// Edit any plain-data value with widgets chosen by reflection — an authored entity, a settings
/// struct. See its header for the vocabulary it shares with the scene serializer.
pub const inspector = @import("widgets/inspector.zig");
/// Move, turn and scale handles over a view, from ImGuizmo. See `gizmo/gizmo.zig`.
pub const gizmo = @import("gizmo/gizmo.zig");
/// A scene shown in a dockable window: its offscreen target and the mappings through its image.
pub const Viewport = @import("widgets/Viewport.zig");
/// Typed drag-and-drop values. See `payload.zig`.
pub const payload = @import("widgets/payload.zig");

/// The DockBuilder flag the bindings lack. See `gui/dock_flags.zig`.
pub const dockspace_node_flags = @import("gui/dock_flags.zig").dockspace_node_flags;

test {
    _ = @import("Gui.zig");
    _ = @import("gui/Platform.zig");
    _ = @import("gui/Renderer.zig");
    _ = @import("widgets/inspector.zig");
    _ = @import("gizmo/gizmo.zig");
    _ = @import("widgets/Viewport.zig");
    _ = @import("widgets/payload.zig");
    _ = @import("gui/dock_flags.zig");
}
