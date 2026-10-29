//! Dear ImGui on egg-9's own interfaces: `Gui` for an app, and ImGui's API as `ig` for building UI
//! with it.
//!
//! It draws through `core.Gpu` and reads input and window state from a `core.WindowSystem.Canvas`, so
//! it runs on any backend the engine runs on, in a window or in any canvas a host provides.
//!
//! An app makes one `Gui` on its canvas, forwards it every window event (`Gui.handleEvent`), and each
//! frame calls `Gui.newFrame`, builds its UI with `ig.*` and the widgets here, then `Gui.render` after
//! anything else it draws to the same canvas.

/// Dear ImGui's API as Zig (`begin`, `text`, typed flags and enums, methods on its structs), generated
/// at build time from dear_bindings' description of ImGui. The short name of an overload takes the
/// common arguments and `*Ex` the full list. UI is built with this directly.
pub const ig = @import("dear_imgui");
/// What an app makes: ImGui's context on a canvas, with its two parts, `Platform` and `Renderer`.
pub const Gui = @import("Gui.zig");
pub const Platform = @import("gui/Platform.zig");
pub const Renderer = @import("gui/Renderer.zig");
/// Edit any plain-data value with widgets chosen by its type — an authored entity, a settings struct.
pub const inspector = @import("widgets/inspector.zig");
/// Move, turn and scale handles over a view, from ImGuizmo.
pub const gizmo = @import("gizmo/gizmo.zig");
/// A scene shown in a dockable window: its offscreen target and the mappings through its image.
pub const Viewport = @import("widgets/Viewport.zig");
/// Typed drag-and-drop values.
pub const payload = @import("widgets/payload.zig");
/// Zig text as the C strings ImGui takes.
pub const c_string = @import("widgets/c_string.zig");

/// `ImGuiDockNodeFlags_DockSpace`, the DockBuilder flag the bindings lack.
pub const dockspace_node_flags = @import("gui/dock_flags.zig").dockspace_node_flags;

test {
    _ = @import("Gui.zig");
    _ = @import("gui/Platform.zig");
    _ = @import("gui/Renderer.zig");
    _ = @import("widgets/inspector.zig");
    _ = @import("gizmo/gizmo.zig");
    _ = @import("widgets/Viewport.zig");
    _ = @import("widgets/payload.zig");
    _ = @import("widgets/c_string.zig");
    _ = @import("gui/dock_flags.zig");
}
