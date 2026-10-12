//! The editor's tests: its own logic that needs no window and no device — the viewport's mappings and
//! input routing, and as they arrive selection, history and the clipboard. A root of its own because the
//! editor's root module is a whole app, which a test binary cannot be.

test {
    _ = @import("Viewport.zig");
    _ = @import("LogBuffer.zig");
    _ = @import("Selection.zig");
    _ = @import("History.zig");
    _ = @import("clipboard.zig");
}
