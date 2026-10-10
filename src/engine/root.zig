const Core = @import("core");
const asset_module = @import("asset");

pub const math = @import("math");
pub const WindowSystem = Core.WindowSystem;
pub const Gpu = Core.Gpu;
pub const rendering = Core.rendering;
pub const Frame = Core.rendering.Frame;
pub const CommandBuffer = Core.rendering.CommandBuffer;
pub const Presentation = Core.Presentation;
/// Asset vocabulary and the three file formats.
///
/// No `Manager` and no `Config`, deliberately: the loader is a *runtime* service, reached through
/// `ctx.assets()`, not something an app constructs. See `src/runtime/AssetManager/`.
pub const asset = struct {
    pub const Kind = asset_module.Kind;
    pub const Handle = asset_module.Handle;
    pub const TextureHandle = asset_module.TextureHandle;
    pub const ShaderHandle = asset_module.ShaderHandle;
    pub const AtlasHandle = asset_module.AtlasHandle;
    /// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
    pub const atlas = asset_module.atlas;
    pub const shader = asset_module.shader;
    pub const texture = asset_module.texture;
    pub const MetaData = asset_module.MetaData;
    pub const Registry = asset_module.Registry;
    pub const Manifest = asset_module.Manifest;
};
pub const camera = @import("camera/camera.zig");

/// The app interface: `Config`, `Desc`, `RuntimeContext` and the `on*` method set a concrete
/// `Application` implements. One path to each — the flat `engine.Config`/`engine.RuntimeContext`
/// aliases that used to sit here were a second spelling of these with no reader.
pub const application = Core.application;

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
/// A game's entities behind generational handles, and the JSON scene format that saves and loads
/// them. The game defines the entity type; see `scene/scene.zig`.
pub const scene = @import("scene/scene.zig");
/// Fixed-capacity containers stored inline, for entity fields that would otherwise be a slice: a
/// name, a short list. See `scene/serialize.zig` for why entities cannot hold slices.
pub const BoundedArray = @import("utils").BoundedArray;
pub const BoundedString = @import("utils").BoundedString;

test {
    // Zig collects tests only from files the root pulls in — without this the binary builds,
    // reports success and runs nothing. See `src/assets/root.zig`, which carries the same block.
    //
    // Every file under `src/engine/`, whether it has tests today or not: naming only the ones that do
    // is how a later test silently runs nowhere.
    _ = @import("rendering/BatchRenderer.zig");
    _ = @import("rendering/FullscreenPass.zig");
    _ = @import("rendering/SceneTarget.zig");
    _ = @import("rendering/TextureTable.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("scene/scene.zig");
    _ = @import("scene/entity_store.zig");
    _ = @import("scene/serialize.zig");
}
