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

/// The asset service: what a game is handed as `game.Services.assets` and an app reaches through
/// `ctx.assets()`. An interface, so a host can hand its game one over its own — the editor serves the
/// tilemaps it is painting this way.
pub const Assets = Core.Assets;
/// A loaded sprite atlas: page texture plus normalised sprite rects. Reached through
/// `ctx.assets().atlas(handle)`.
pub const Atlas = Core.Atlas;

/// The 2D renderer and the components it draws (root `CLAUDE.md`, Structure: a component lives under
/// the system that consumes it). Its passes, scene images and shaders are private; see `renderer2d/`.
///
/// Grouped here rather than in a namespace file inside the directory, as `camera/camera.zig` is: that
/// file would be `renderer2d.zig` beside `Renderer2D.zig`, which a case-insensitive disk takes for the
/// same file.
pub const renderer2d = struct {
    /// The renderer: background layers, then depth-sorted sprites, into scene images it owns, copied
    /// to whatever output `render` is handed.
    pub const Renderer2D = @import("renderer2d/Renderer2D.zig");
    /// Sprites: the `Sprite` component, `SpriteRef`, and turning one into a quad.
    pub const sprite = @import("renderer2d/sprite/sprites.zig");
    /// Tilemaps, drawn: the `Tilemap` component and the quads a map's cells make. What collides is
    /// physics' (`physics.tilemap`).
    pub const tilemap = @import("renderer2d/tilemap/tilemaps.zig");
};
/// Authored scene data — a game-defined entity type keyed by uuid — and the JSON format it is saved
/// and loaded in. See `scene/scene.zig` for the authored/live split.
pub const scene = @import("scene/scene.zig");
/// Values behind generational handles — what a game keeps its live entities in, as
/// `SlotMap(.entity, Live)`, if it likes; the physics world keeps its bodies in one. Knows nothing about
/// scenes or uuids. See `utils/slot_map.zig`.
pub const SlotMap = @import("utils").SlotMap;
pub const SlotHandle = @import("utils").SlotHandle;
/// Fixed-capacity containers stored inline, for entity fields that would otherwise be a slice: a
/// name, a short list. See `scene/serialize.zig` for why entities cannot hold slices.
pub const BoundedArray = @import("utils").BoundedArray;
pub const BoundedString = @import("utils").BoundedString;

/// The assets one owner has loaded, any kind, one reference each, given back in `deinit`. See
/// `assets/AssetSet.zig`.
pub const AssetSet = @import("assets/AssetSet.zig");
/// 2D collision: colliders, a `World` of bodies, the contacts between them, and the components it
/// consumes — `BodyDesc`, `tilemap.TilemapCollider`.
pub const physics = @import("physics/physics.zig");
/// Lines, arrows and outlines drawn through `Renderer2D` for seeing what a game does, and the physics
/// world drawn with them. See `debug_draw.zig`.
pub const debug_draw = @import("debug_draw.zig");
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
    _ = @import("renderer2d/sprite/SpriteRef.zig");
    _ = @import("renderer2d/sprite/Sprite.zig");
    _ = @import("renderer2d/sprite/sprites.zig");
    _ = @import("renderer2d/tilemap/Tilemap.zig");
    _ = @import("renderer2d/tilemap/tilemaps.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("scene/scene.zig");
    _ = @import("scene/serialize.zig");
    _ = @import("camera/PanZoom.zig");
    _ = @import("camera/Follow.zig");
    _ = @import("assets/AssetSet.zig");
    _ = @import("time.zig");
    _ = @import("debug_draw.zig");
    _ = @import("physics/physics.zig");
    _ = @import("game/game.zig");
}
