//! The runtime's own tests: what runs without an app or a window — the asset manager headless, the
//! fixed step's pacing, the loop's clocks, a headless run read from the environment, the memory
//! clipboard, the captures' schedule and the silent output rendering a real mixer. It names every file that compiles without an app, so a test
//! written in any of them runs. A root of its own because the `runtime`
//! module is a per-app template that needs `install_options` and an `app`, which a test has neither of.

test {
    _ = @import("asset_manager/manager.zig");
    _ = @import("presentation/CanvasWindow.zig");
    _ = @import("presentation/CanvasOffscreen.zig");
    _ = @import("presentation/MemoryClipboard.zig");
    _ = @import("presentation/Capture.zig");
    _ = @import("platform/shutdown.zig");
    _ = @import("platform/loop.zig");
    _ = @import("platform/headless.zig");
    _ = @import("platform/audio/SilentOutput.zig");
    _ = @import("asset_manager/install_root.zig");
    _ = @import("asset_manager/testing.zig");
    _ = @import("pacing/FixedStep.zig");
}
