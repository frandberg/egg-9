//! Dear ImGui on egg-9: `Gui` for an app, and the raw C API as `c` for building UI with it.
//!
//! An `*_integration` module in the naming rule's sense: it bridges two concrete things — ImGui and
//! the engine's interfaces — and belongs to neither. Built on `core` and `egg-9` only, so it runs on
//! any backend the engine runs on. See `src/imgui/CLAUDE.md`.

/// The cimgui C API (`igBegin`, `igText`, …), translated from `cimgui.h`. UI is built with this
/// directly; a Zig-flavoured wrapper over all of ImGui is not attempted.
pub const c = @import("cimgui");
pub const Gui = @import("Gui.zig");
pub const Platform = @import("Platform.zig");
pub const Renderer = @import("Renderer.zig");
/// Edit any plain-data value with widgets chosen by reflection — an authored entity, a settings
/// struct. See its header for the vocabulary it shares with the scene serializer.
pub const inspector = @import("inspector.zig");

test {
    _ = @import("Gui.zig");
    _ = @import("Platform.zig");
    _ = @import("Renderer.zig");
    _ = @import("inspector.zig");
}
