pub const WindowSystem = @import("window_system/WindowSystem.zig");
pub const Gpu = @import("gpu/gpu.zig");
pub const rendering = @import("rendering/rendering.zig");
pub const Input = @import("input/Input.zig");
/// The fold from window events to `Input`'s state. Public so a host — an editor running a game — can
/// keep its own, fed with only the events meant for what it hosts.
pub const InputState = @import("input/InputState.zig");
pub const Assets = @import("assets/Assets.zig");
/// A loaded sprite atlas — the page texture plus its layout resolved into normalised rects.
pub const Atlas = Assets.Atlas;
/// A loaded texture asset: the GPU texture, its size and its scale.
pub const Texture = Assets.Texture;

test {
    // Zig only collects tests from files the root actually pulls in. Without this the `core` test
    // binary builds, reports success and runs nothing — see `src/assets/root.zig`, which carries the
    // same block for the same reason.
    _ = @import("assets/Atlas.zig");
    _ = @import("assets/Texture.zig");
    _ = @import("gpu/format.zig");
    _ = @import("gpu/Texture.zig");
    _ = @import("input/InputState.zig");
}
