pub const WindowSystem = @import("window_system/WindowSystem.zig");
pub const Gpu = @import("gpu/gpu.zig");
pub const rendering = @import("renderer/rendering.zig");
pub const Input = @import("input/Input.zig");
/// The fold from window events to `Input`'s state. Public so a host — an editor running a game — can
/// keep its own, fed with only the events meant for what it hosts.
pub const InputState = @import("input/InputState.zig");
pub const Assets = @import("assets/Assets.zig");
/// Changing what a loaded asset holds — an app's capability, never handed to a game by default.
pub const AssetEdits = @import("assets/AssetEdits.zig");
/// A loaded sprite atlas — the page texture plus its layout resolved into normalised rects.
pub const Atlas = Assets.Atlas;

test {
    // Zig only collects tests from files the root actually pulls in. Without this the `core` test
    // binary builds, reports success and runs nothing — see `src/assets/root.zig`, which carries the
    // same block for the same reason.
    _ = @import("assets/Atlas.zig");
    _ = @import("gpu/format.zig");
    _ = @import("input/InputState.zig");
}
