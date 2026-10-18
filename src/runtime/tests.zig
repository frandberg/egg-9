//! The runtime's own tests: what runs without an app or a window — the asset manager headless, and the
//! pure pieces the run loop keeps. A root of its own because the `runtime` module is a per-app
//! template that needs `install_options` and an `app`, which a test has neither of.

test {
    _ = @import("asset_manager/Manager.zig");
    _ = @import("asset_manager/mipmaps.zig");
    _ = @import("presentation/CanvasWindow.zig");
}
