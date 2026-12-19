//! The backend-agnostic contract: the GPU device and frame recording, the window system, input, audio
//! and the asset service. Games, apps and backends meet here; none of them names another's concrete types.

pub const WindowSystem = @import("window_system/window_system.zig");
pub const Gpu = @import("gpu/gpu.zig");
pub const rendering = @import("rendering/rendering.zig");
pub const Input = @import("input/Input.zig");
/// The fold from window events to `Input`'s state. Public so a host — an editor running a game — can
/// keep its own, fed with only the events meant for what it hosts.
pub const InputState = @import("input/InputState.zig");
/// The asset service, and what it hands back: a loaded atlas is `Assets.Atlas`, a texture
/// `Assets.Texture`, a font `Assets.Font`, a sound `Assets.Sound` — one spelling each.
pub const Assets = @import("assets/Assets.zig");
/// Audio: sounds, voices, buses and the listener, as a view of a mixer rooted at one bus.
pub const Audio = @import("audio/Audio.zig");
/// Errors across a binary boundary: each interface's error set, narrowed where it is implemented and
/// translated by name where it is received.
pub const boundary = @import("boundary/boundary.zig");

test {
    // Zig collects tests only from files the root pulls in for analysis. Without this block the
    // `core` test binary builds, reports success and runs nothing.
    _ = @import("assets/Atlas.zig");
    _ = @import("assets/Texture.zig");
    _ = @import("assets/Font.zig");
    _ = @import("assets/Mesh.zig");
    _ = @import("assets/CollisionMesh.zig");
    _ = @import("assets/MeshTriangles.zig");
    _ = @import("assets/Sound.zig");
    _ = @import("gpu/format.zig");
    _ = @import("gpu/texture.zig");
    _ = @import("input/InputState.zig");
    _ = @import("assets/Assets.zig");
    _ = @import("gpu/gpu.zig");
    _ = @import("gpu/Context.zig");
    _ = @import("gpu/Limits.zig");
    _ = @import("gpu/buffer.zig");
    _ = @import("gpu/offscreen_target.zig");
    _ = @import("gpu/pipeline.zig");
    _ = @import("gpu/pipeline_layout.zig");
    _ = @import("gpu/sampler.zig");
    _ = @import("gpu/shader_constants.zig");
    _ = @import("gpu/surface.zig");
    _ = @import("gpu/write.zig");
    _ = @import("input/Input.zig");
    _ = @import("input/actions.zig");
    _ = @import("input/gamepad.zig");
    _ = @import("input/keys.zig");
    _ = @import("rendering/rendering.zig");
    _ = @import("rendering/CommandBuffer.zig");
    _ = @import("rendering/Frame.zig");
    _ = @import("rendering/render_pass.zig");
    _ = @import("rendering/render_target.zig");
    _ = @import("window_system/window_system.zig");
    _ = @import("window_system/Gamepads.zig");
    _ = @import("window_system/Canvas.zig");
    _ = @import("window_system/Clipboard.zig");
    _ = @import("window_system/Context.zig");
    _ = @import("window_system/cursor.zig");
    _ = @import("window_system/event.zig");
    _ = @import("window_system/window.zig");
    _ = @import("boundary/boundary.zig");
    _ = @import("audio/Audio.zig");
    _ = @import("audio/sound.zig");
    _ = @import("audio/voice.zig");
    _ = @import("audio/bus.zig");
}
