const Core = @import("core");
const asset_module = @import("asset");

pub const math = @import("math");
pub const WindowSystem = Core.WindowSystem;
/// The polled input state `ctx.input()` returns. Exported because engine APIs take it
/// (`camera.PanZoom.update`) and a game passing it to its own functions has to name it.
pub const Input = Core.Input;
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
    pub const SceneHandle = asset_module.SceneHandle;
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
/// Tiled, parallax-scrolled background layers, drawn into a `SceneTarget` before the sprites, and the
/// scene's clear.
pub const BackgroundPass = @import("rendering/BackgroundPass.zig");
/// Draws a `SceneTarget` over the whole of another target — the scene-to-screen blit, and where
/// post-processing belongs.
pub const FullscreenPass = @import("rendering/FullscreenPass.zig");
/// A bindless texture table — sampler, texture array, and the layout/pool/set carrying them — for a
/// render system to own one of. Public so render systems outside the engine (the ImGui integration)
/// build theirs the same way rather than by hand.
pub const TextureTable = @import("rendering/TextureTable.zig");
/// The engine's 2D renderer: owns a `SceneTarget` and runs `BackgroundPass`, `BatchRenderer` and
/// `FullscreenPass` over it in order, onto a surface or an offscreen target.
pub const Renderer2D = @import("rendering/Renderer2D.zig");
/// A window, its surface and a `Renderer2D` presenting into it, created, resized and torn down
/// together.
pub const WindowView = @import("rendering/WindowView.zig");
/// Authored scene data — a game-defined entity type keyed by uuid — and the JSON format it is saved
/// and loaded in. See `scene/scene.zig` for the authored/live split.
pub const scene = @import("scene/scene.zig");
/// An optional container for a game's live entities, behind generational handles. Knows nothing about
/// scenes or uuids; a game opts in by using it.
pub const EntityStore = @import("entities/entity_store.zig").EntityStore;
pub const EntityHandle = @import("entities/entity_store.zig").EntityHandle;
/// Fixed-capacity containers stored inline, for entity fields that would otherwise be a slice: a
/// name, a short list. See `scene/serialize.zig` for why entities cannot hold slices.
pub const BoundedArray = @import("utils").BoundedArray;
pub const BoundedString = @import("utils").BoundedString;

/// A sprite named in authored data — atlas plus sprite *name* — and the set of atlases an owner has
/// loaded, which resolves one into a drawable `BatchRenderer.Quad`. See `sprite/AtlasSet.zig`.
pub const SpriteRef = @import("sprite/SpriteRef.zig");
pub const AtlasSet = @import("sprite/AtlasSet.zig").AtlasSet;
pub const SpritePlacement = @import("sprite/AtlasSet.zig").Placement;
/// 2D collision detection: colliders, a `World` of bodies, and the contacts between them.
pub const physics = @import("physics/physics.zig");
/// Duration-to-seconds for per-second rates in `onUpdate`.
pub const time = @import("time.zig");

test {
    // Zig collects tests only from files the root pulls in — without this the binary builds,
    // reports success and runs nothing. See `src/assets/root.zig`, which carries the same block.
    //
    // Every file under `src/engine/`, whether it has tests today or not: naming only the ones that do
    // is how a later test silently runs nowhere. Directories with a root of their own (`physics/`,
    // `scene/` via `scene_test.zig`) are reached through that root's own test block.
    _ = @import("rendering/BatchRenderer.zig");
    _ = @import("rendering/BackgroundPass.zig");
    _ = @import("rendering/FullscreenPass.zig");
    _ = @import("rendering/SceneTarget.zig");
    _ = @import("rendering/TextureTable.zig");
    _ = @import("rendering/Renderer2D.zig");
    _ = @import("rendering/WindowView.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("scene/scene.zig");
    _ = @import("entities/entity_store.zig");
    _ = @import("scene/serialize.zig");
    _ = @import("camera/PanZoom.zig");
    _ = @import("camera/Follow.zig");
    _ = @import("sprite/SpriteRef.zig");
    _ = @import("sprite/AtlasSet.zig");
    _ = @import("time.zig");
    _ = @import("physics/physics.zig");
}
