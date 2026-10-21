//! The engine's surface (root `CLAUDE.md`, Structure: a namespace mirrors the tree). Three kinds of
//! entry and nothing else:
//!
//! - **the lower modules an app uses** — `math` and `utils` forwarded whole, and the part of `asset`
//!   an app reads, curated (below) — so an app imports `egg-9` alone;
//! - **`core`'s vocabulary**, by its own namespaces — `Gpu`, `rendering`, `WindowSystem`, `Input`,
//!   `InputState`, `Assets`;
//! - **one entry per engine system**, each its directory's namespace or the one type it exists for —
//!   `AssetSet`, `camera`, `renderer2d`, `entities`, `scene`, `physics`.
//!
//! One spelling per thing: a colour is `math.Color`, a frame `rendering.Frame`, a live-entity map
//! `utils.SlotMap`. The root used to restate those flat beside their namespaces, and carried
//! `debug_draw` and `time` as loose files of its own.

const Core = @import("core");
const asset_module = @import("asset");

pub const math = @import("math");
/// Containers and identity an app's data is built from — `SlotMap` for live entities,
/// `BoundedString`/`BoundedArray` for authored fields that would otherwise be slices, `Uuid` — and
/// `time.seconds` for per-second rates. See `src/utils/`.
pub const utils = @import("utils");
/// The asset vocabulary an app uses: handles, kinds and the formats it reads — atlas layouts,
/// tilemaps, font layouts, the shader and texture metadata.
///
/// No `Manager` and no `Config`, deliberately: the loader is a *runtime* service, reached through
/// `Context.assets`, not something an app constructs. See `src/runtime/asset_manager/`. No `Registry` or
/// `Manifest` either: those are the authoring and install formats, which a tool — the editor's
/// registry index, `asset_registry` — reads from the `asset` module itself.
pub const asset = struct {
    pub const Kind = asset_module.Kind;
    pub const Handle = asset_module.Handle;
    pub const TextureHandle = asset_module.TextureHandle;
    pub const ShaderHandle = asset_module.ShaderHandle;
    pub const AtlasHandle = asset_module.AtlasHandle;
    pub const SceneHandle = asset_module.SceneHandle;
    pub const TilemapHandle = asset_module.TilemapHandle;
    pub const PrefabHandle = asset_module.PrefabHandle;
    pub const FontHandle = asset_module.FontHandle;
    /// An authored entity's identity, in a scene and in what refers to one.
    pub const EntityUuid = asset_module.EntityUuid;
    /// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
    pub const AtlasLayout = asset_module.AtlasLayout;
    pub const shader = asset_module.shader;
    pub const texture = asset_module.texture;
    pub const Tilemap = asset_module.Tilemap;
    /// A baked font: its glyphs in a distance-field page, their advances and kerning, its metrics.
    pub const FontLayout = asset_module.FontLayout;
    pub const MetaData = asset_module.MetaData;
};

pub const WindowSystem = Core.WindowSystem;
/// The polled input state an app's `onUpdate` is handed. Exported
/// because engine APIs take it (`camera.PanZoom.update`) and an app passing it to its own functions
/// has to name it.
pub const Input = Core.Input;
/// The fold from window events to an `Input` — what `application.Hosted` keeps for the app it runs.
pub const InputState = Core.InputState;
pub const Gpu = Core.Gpu;
/// Frame-scoped recording: `Frame`, `CommandBuffer`, `RenderPass`, `RenderTarget`.
pub const rendering = Core.rendering;
/// The asset service an app is handed (`Context.assets`). An interface, so a host can hand what it runs
/// one over its own — the editor serves the tilemaps it is painting and the scene it is editing this
/// way. A loaded atlas is `Assets.Atlas`, a texture `Assets.Texture`.
pub const Assets = Core.Assets;
/// Each interface's one error set, across a binary boundary: what an implementation narrows onto
/// (`implement`, `narrowing`) — a host serving what it runs its own `Assets`, its own canvas.
pub const boundary = Core.boundary;

/// The assets one owner has loaded, any kind, one reference each, given back in `deinit`. See
/// `assets/AssetSet.zig`.
pub const AssetSet = @import("assets/AssetSet.zig");
pub const camera = @import("camera/camera.zig");
/// The 2D renderer and the components it draws (root `CLAUDE.md`, Structure: a component lives under
/// the system that consumes it). Its passes, scene images and shaders are private; see `renderer2d/`.
///
/// Grouped here rather than in a namespace file inside the directory, as `camera/camera.zig` is: that
/// file would be `renderer2d.zig` beside `Renderer2D.zig`, which a case-insensitive disk takes for the
/// same file.
pub const renderer2d = struct {
    /// The renderer: background layers, then depth-sorted sprites, into scene images it owns; lit,
    /// bloomed and tonemapped onto whatever output `render` is handed; a screen layer over that.
    pub const Renderer2D = @import("renderer2d/Renderer2D.zig");
    /// Sprites: the `Sprite` component, `SpriteRef`, turning one into a quad, and animation — the
    /// `SpriteAnimation` component and the `Playback` clock.
    pub const sprite = @import("renderer2d/sprite/sprites.zig");
    /// Tilemaps, drawn: the `Tilemap` component and the quads a map's cells make. What collides is
    /// physics' (`physics.tilemap`).
    pub const tilemap = @import("renderer2d/tilemap/tilemaps.zig");
    /// Text: the `Text` component, laying a string out in a font, and drawing it as distance-field
    /// quads.
    pub const text = @import("renderer2d/text/texts.zig");
    /// The screen layer's space — pixels of the output, from its bottom-left — and placing against
    /// its corners and edges.
    pub const screen = @import("renderer2d/screen.zig");
    /// Light: the `Light` component and the `Environment` (ambient, exposure, tonemap, bloom).
    pub const light = @import("renderer2d/light/lights.zig");
};
/// Authored entities and how they are stored and saved: uuid-keyed components in a JSON format,
/// generic over the component set, with the components every system consumes, `Transform` and `Tag`.
/// The machinery under `scene`; see `entities/entities.zig` for the authored/live split.
pub const entities = @import("entities/entities.zig");
/// Scenes as an app uses them: the engine's components and nothing else (`scene.Scene`), a tagged
/// entity findable by its tag. Above every system, since its component set names each one's components.
pub const scene = @import("scene/scene.zig");
/// 2D collision: colliders, a `World` of bodies, the contacts between them, and the components it
/// consumes — `BodyDesc`, `tilemap.TilemapCollider`.
pub const physics = @import("physics/physics.zig");

test {
    // Zig collects tests only from files the root pulls in — without this the binary builds,
    // reports success and runs nothing. See `src/assets/root.zig`, which carries the same block.
    //
    // Every file under `src/engine/`, whether it has tests today or not: naming only the ones that do
    // is how a later test silently runs nowhere. A directory with a namespace file of its own
    // (`entities/`, `scene/`, `physics/`, `renderer2d/sprite/`, `renderer2d/tilemap/`, `renderer2d/text/`,
    // `renderer2d/light/`) names its files in that file's test block, and is reached through it.
    _ = @import("renderer2d/Renderer2D.zig");
    _ = @import("renderer2d/SpritePass.zig");
    _ = @import("renderer2d/BackgroundPass.zig");
    _ = @import("renderer2d/PostPass.zig");
    _ = @import("renderer2d/LightPass.zig");
    _ = @import("renderer2d/BloomPass.zig");
    _ = @import("renderer2d/fullscreen.zig");
    _ = @import("renderer2d/pipeline_cache.zig");
    _ = @import("renderer2d/record_buffer.zig");
    _ = @import("renderer2d/SceneImages.zig");
    _ = @import("renderer2d/Lines.zig");
    _ = @import("renderer2d/screen.zig");
    _ = @import("renderer2d/light/lights.zig");
    _ = @import("renderer2d/sprite/sprites.zig");
    _ = @import("renderer2d/tilemap/tilemaps.zig");
    _ = @import("renderer2d/text/texts.zig");
    _ = @import("camera/camera.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("camera/PanZoom.zig");
    _ = @import("camera/Follow.zig");
    _ = @import("entities/entities.zig");
    _ = @import("assets/AssetSet.zig");
    _ = @import("physics/physics.zig");
    _ = @import("scene/scene.zig");
}
