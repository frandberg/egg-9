//! The runtime's own tests: what runs without an app or a window — the asset manager headless, its mip
//! levels and its byte conversion, and the fixed step's pacing. It names every file that compiles
//! without an app, so a test written in any of them runs. A root of its own because the `runtime`
//! module is a per-app template that needs `install_options` and an `app`, which a test has neither of.

test {
    _ = @import("asset_manager/manager.zig");
    _ = @import("asset_manager/mipmaps.zig");
    _ = @import("presentation/CanvasWindow.zig");
    _ = @import("platform/shutdown.zig");
    _ = @import("platform/loop.zig");
    _ = @import("asset_manager/image_loader.zig");
    _ = @import("asset_manager/install_root.zig");
    _ = @import("asset_manager/testing.zig");
    _ = @import("pacing/FixedStep.zig");
}
