pub const application = @import("application/application.zig");

pub const WindowSystem = @import("window_system/WindowSystem.zig");
pub const Graphics = @import("graphics/Graphics.zig");
pub const rendering = @import("renderer/rendering.zig");
pub const Presentation = @import("presentation/Presentation.zig");
pub const Input = @import("input/Input.zig");
pub const Assets = @import("assets/Assets.zig").Assets;
/// A loaded sprite atlas — the page texture plus its layout resolved into normalised rects. A
/// sibling of `Assets` rather than a member, since `Assets` is a function of `Config`.
pub const Atlas = @import("assets/Atlas.zig");

pub const Application = application;
pub const Config = application.Config;
pub const GraphicsApi = application.GraphicsApi;
pub const WindowSystemApi = application.WindowSystemApi;
pub const RuntimeContext = application.RuntimeContext;
pub const RuntimeControls = application.RuntimeControls;

test {
    // Zig only collects tests from files the root actually pulls in. Without this the `core` test
    // binary builds, reports success and runs nothing — see `src/assets/root.zig`, which carries the
    // same block for the same reason.
    _ = @import("assets/Atlas.zig");
}
