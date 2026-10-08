pub const Core = @import("core");
const asset = @import("asset");

pub const math = @import("math");
pub const WindowSystem = Core.WindowSystem;
pub const Graphics = Core.Graphics;
pub const rendering = Core.rendering;
pub const Frame = Core.rendering.Frame;
pub const CommandBuffer = Core.rendering.CommandBuffer;
pub const Presentation = Core.Presentation;
/// Asset vocabulary and file formats. `Config`/`Manager` are deliberately absent: the runtime
/// asset *loader* was part of the deleted `src/engine/asset/` and hasn't been rebuilt yet — see
/// `src/runtime/AssetManager/`, which is still orphaned. Add them back here only once that loader
/// exists again.
pub const Asset = struct {
    pub const Kind = asset.Kind;
    pub const Handle = asset.Handle;
    pub const TextureHandle = asset.TextureHandle;
    pub const ShaderHandle = asset.ShaderHandle;
    pub const AtlasHandle = asset.AtlasHandle;
    /// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
    pub const atlas = asset.atlas;
    pub const MetaData = asset.MetaData;
    pub const Registry = asset.Registry;
    pub const Manifest = asset.Manifest;
};
pub const camera = @import("camera/camera.zig");

pub const application = Core.application;
pub const Config = Core.Config;
pub const GraphicsApi = Core.GraphicsApi;
pub const WindowSystemApi = Core.WindowSystemApi;
pub const RuntimeContext = Core.RuntimeContext;

/// A loaded sprite atlas: page texture plus normalised sprite rects. Reached through
/// `ctx.assets().atlas(handle)`.
pub const Atlas = Core.Atlas;

pub const BatchRenderer = @import("rendering/BatchRenderer.zig");
/// The colour and depth images a scene is rendered into, owned together and resized together.
/// Renderers are handed one; they do not own render targets.
pub const SceneTarget = @import("rendering/SceneTarget.zig");
/// Draws a `SceneTarget` over the whole of another target — the scene-to-screen blit, and where
/// post-processing belongs.
pub const FullscreenPass = @import("rendering/FullscreenPass.zig");

test {
    // Zig collects tests only from files the root pulls in — without this the binary builds,
    // reports success and runs nothing. See `src/assets/root.zig`, which carries the same block.
    //
    // Every file under `src/engine/`, whether it has tests today or not: naming only the ones that do
    // is how a later test silently runs nowhere.
    _ = @import("rendering/BatchRenderer.zig");
    _ = @import("rendering/FullscreenPass.zig");
    _ = @import("rendering/SceneTarget.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/orthographic.zig");
}
