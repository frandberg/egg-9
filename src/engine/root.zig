const Core = @import("core");
const asset_module = @import("asset");

pub const math = @import("math");
/// A linear RGBA colour — a tint, a clear colour. Its own type rather than a `Vec4f`, so an editor
/// knows a colour when it sees one (`imgui_integration.inspector` shows a picker for it).
pub const Color = math.Color;
pub const WindowSystem = Core.WindowSystem;
/// The polled input state `ctx.input()` returns, and what a hosted game's `update` is handed. Exported
/// because engine APIs take it (`camera.PanZoom.update`) and a game passing it to its own functions has
/// to name it.
pub const Input = Core.Input;
/// The fold from window events to an `Input`. A host keeps one to give a game only the events meant for
/// it — the editor, while it plays the scene.
pub const InputState = Core.InputState;
pub const Gpu = Core.Gpu;
pub const rendering = Core.rendering;
pub const Frame = Core.rendering.Frame;
pub const CommandBuffer = Core.rendering.CommandBuffer;
pub const Presentation = Core.Presentation;
/// The asset vocabulary a game uses: handles, kinds and the formats it reads — atlas layouts, tilemaps,
/// the shader and texture metadata.
///
/// No `Manager` and no `Config`, deliberately: the loader is a *runtime* service, reached through
/// `ctx.assets()`, not something an app constructs. See `src/runtime/AssetManager/`. No `Registry` or
/// `Manifest` either: those are the authoring and install formats, which a tool — the editor's asset
/// catalog, `asset_tool` — reads from the `asset` module itself.
pub const asset = struct {
    pub const Kind = asset_module.Kind;
    pub const Handle = asset_module.Handle;
    pub const TextureHandle = asset_module.TextureHandle;
    pub const ShaderHandle = asset_module.ShaderHandle;
    pub const AtlasHandle = asset_module.AtlasHandle;
    pub const SceneHandle = asset_module.SceneHandle;
    pub const TilemapHandle = asset_module.TilemapHandle;
    /// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
    pub const atlas = asset_module.atlas;
    pub const shader = asset_module.shader;
    pub const texture = asset_module.texture;
    pub const tilemap = asset_module.tilemap;
    pub const MetaData = asset_module.MetaData;
};
pub const camera = @import("camera/camera.zig");

/// The app interface: `Config`, `Desc`, `RuntimeContext` and the `on*` method set a concrete
/// `Application` implements. One path to each — the flat `engine.Config`/`engine.RuntimeContext`
/// aliases that used to sit here were a second spelling of these with no reader.
pub const application = Core.application;

/// A loaded sprite atlas: page texture plus normalised sprite rects. Reached through
/// `ctx.assets().atlas(handle)`.
pub const Atlas = Core.Atlas;

/// The engine's 2D renderer: background layers, then depth-sorted sprites, into scene images it owns,
/// copied to whatever output `render` is handed. Its passes are private; see `renderer2d/`.
pub const Renderer2D = @import("renderer2d/Renderer2D.zig");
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

/// A sprite named in authored data — atlas plus sprite *name*; `AssetSet.resolveSprite` turns one
/// into a drawable `Renderer2D.Quad`.
pub const SpriteRef = @import("sprite/SpriteRef.zig");
/// The standard sprite component of an authored entity: a `SpriteRef` and a tint, placed by the
/// entity's `scene.Transform`.
pub const Sprite = @import("sprite/Sprite.zig");
pub const SpritePlacement = @import("sprite/placement.zig").Placement;
/// The assets one owner has loaded, any kind, one reference each, given back in `deinit`. See
/// `AssetSet.zig`.
pub const AssetSet = @import("AssetSet.zig");
/// What an authored scene looks like, drawn from its components — for showing a scene without running
/// its game. See `SceneDrawing.zig`.
pub const SceneDrawing = @import("SceneDrawing.zig").SceneDrawing;
/// Tilemaps: a grid of atlas tiles as one authored entity. `Tilemap` is the component; the namespace
/// turns one into quads and into merged static bodies. See `tilemap/tilemaps.zig`.
pub const tilemap = @import("tilemap/tilemaps.zig");
pub const Tilemap = tilemap.Tilemap;
/// 2D collision detection: colliders, a `World` of bodies, and the contacts between them.
pub const physics = @import("physics/physics.zig");
/// Duration-to-seconds for per-second rates in `onUpdate`.
pub const time = @import("time.zig");
/// A game as a piece a host runs: the interface a game implements, the `Services` it is handed, and
/// what it may ask of its host. See `game/game.zig`.
pub const game = @import("game/game.zig");

test {
    // Zig collects tests only from files the root pulls in — without this the binary builds,
    // reports success and runs nothing. See `src/assets/root.zig`, which carries the same block.
    //
    // Every file under `src/engine/`, whether it has tests today or not: naming only the ones that do
    // is how a later test silently runs nowhere. Directories with a root of their own (`physics/`,
    // `scene/` via `scene_test.zig`) are reached through that root's own test block.
    _ = @import("renderer2d/Renderer2D.zig");
    _ = @import("renderer2d/SpritePass.zig");
    _ = @import("renderer2d/BackgroundPass.zig");
    _ = @import("renderer2d/BlitPass.zig");
    _ = @import("renderer2d/SceneImages.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("scene/scene.zig");
    _ = @import("entities/entity_store.zig");
    _ = @import("scene/serialize.zig");
    _ = @import("camera/PanZoom.zig");
    _ = @import("camera/Follow.zig");
    _ = @import("sprite/SpriteRef.zig");
    _ = @import("sprite/Sprite.zig");
    _ = @import("tilemap/tilemaps.zig");
    _ = @import("sprite/placement.zig");
    _ = @import("AssetSet.zig");
    _ = @import("SceneDrawing.zig");
    _ = @import("time.zig");
    _ = @import("physics/physics.zig");
    _ = @import("game/game.zig");
}
