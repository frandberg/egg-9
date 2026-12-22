//! egg-9, the engine: what a game builds with. An app imports this module for its systems and the
//! `application` module for what it is (an app's declaration, its context, the callbacks a host
//! calls).
//!
//! The namespace mirrors the tree, and each thing has one spelling:
//!
//! - **the lower modules an app uses** — `math` (vectors, `Transform2D`, `Color`, `Grid`) and `utils`
//!   forwarded whole, and the part of `asset` an app reads — so an app imports `egg-9` alone;
//! - **`core`'s vocabulary**, by its own namespaces — `Gpu`, `rendering`, `WindowSystem`, `Input`,
//!   `InputState`, `Assets`, `boundary`;
//! - **one entry per engine system** — `AssetSet`, `camera`, `renderer2d`, `renderer3d`, `audio`, `animation`,
//!   `scene`, `scene2d` and `scene3d`, `World2D`, `World3D`, `physics2d` and `physics3d`, `ui`, and what
//!   several systems are built from, `render_parts` and `physics_parts`.
//!
//! A color is `math.Color`, a frame `rendering.Frame`, a live-entity map `utils.SlotMap`.

const Core = @import("core");
const asset_module = @import("asset");

pub const math = @import("math");
/// Containers and identity an app's data is built from — `SlotMap` for live entities,
/// `BoundedString`/`BoundedArray` for authored fields that would otherwise be slices, `Uuid` — and
/// `time.seconds` for per-second rates. See `src/utils/`.
pub const utils = @import("utils");
/// The asset vocabulary an app uses: handles, kinds and the formats it reads — atlas layouts, a
/// scene's envelope, tilemaps, font, mesh and collision mesh layouts, the shader and texture metadata. Assets are loaded through the `Assets`
/// service an app is handed (`Context.assets`); an app never constructs a loader.
pub const asset = struct {
    pub const Kind = asset_module.Kind;
    pub const Handle = asset_module.Handle;
    pub const TextureHandle = asset_module.TextureHandle;
    pub const ShaderHandle = asset_module.ShaderHandle;
    pub const AtlasHandle = asset_module.AtlasHandle;
    pub const SceneHandle = asset_module.SceneHandle;
    pub const TilemapHandle = asset_module.TilemapHandle;
    pub const PrefabHandle = asset_module.PrefabHandle;
    pub const AnimatorHandle = asset_module.AnimatorHandle;
    /// An animator's parameters, typed by kind: what the generated `<animator>_parameters` names and
    /// `animation.AnimatorSet.setBool` and its kin take.
    pub const BoolParameter = asset_module.BoolParameter;
    pub const FloatParameter = asset_module.FloatParameter;
    pub const Trigger = asset_module.Trigger;
    pub const FontHandle = asset_module.FontHandle;
    pub const MeshHandle = asset_module.MeshHandle;
    pub const CollisionMeshHandle = asset_module.CollisionMeshHandle;
    pub const SoundHandle = asset_module.SoundHandle;
    pub const RigHandle = asset_module.RigHandle;
    pub const RigClipHandle = asset_module.RigClipHandle;
    /// A rig's bones, slots, parts, constraints and masks, and a clip's events, each with its asset: what
    /// the generated `<rig>_bones`, `<rig>_slots`, `<rig>_attachments`, `<rig>_constraints`,
    /// `<rig>_masks` and `<clip>_events` name and the world's rig calls take.
    pub const RigBone = asset_module.RigBone;
    pub const RigSlot = asset_module.RigSlot;
    pub const RigAttachment = asset_module.RigAttachment;
    pub const RigConstraint = asset_module.RigConstraint;
    pub const RigMask = asset_module.RigMask;
    pub const RigEvent = asset_module.RigEvent;
    /// An authored entity's identity, in a scene and in what refers to one.
    pub const EntityUuid = asset_module.EntityUuid;
    /// An entity's identity within its prefab's file, which no scene holds.
    pub const PrefabEntityUuid = asset_module.PrefabEntityUuid;
    /// A prefab's entity, named with its prefab: what finds an instance's entity
    /// (`scene2d.findInstanceEntity`).
    pub const PrefabEntity = asset_module.PrefabEntity;
    /// The sprite-atlas layout format — Aseprite/TexturePacker JSON, adopted rather than invented.
    pub const AtlasLayout = asset_module.AtlasLayout;
    pub const shader = asset_module.shader;
    pub const texture = asset_module.texture;
    /// A scene file's envelope: the kinds of scene (`scene.Format`, what `engine.scene.loadFormat`
    /// answers) and how a file says which it is.
    pub const scene = asset_module.scene;
    pub const Tilemap = asset_module.Tilemap;
    /// A rig file: bones, slots and parts (`rig2d`).
    pub const Rig = asset_module.Rig;
    /// A rig clip file: one animation of a rig.
    pub const RigClip = asset_module.RigClip;
    /// A baked font: its glyphs in a distance-field page, their advances and kerning, its metrics.
    pub const FontLayout = asset_module.FontLayout;
    /// A baked mesh: its buffer of vertices and indices, its submeshes, materials and pages.
    pub const MeshLayout = asset_module.MeshLayout;
    /// A baked collision mesh: its triangles, which of their edges are real, and a tree of boxes.
    pub const CollisionMeshLayout = asset_module.CollisionMeshLayout;
};

pub const WindowSystem = Core.WindowSystem;
/// The polled input state an app's `onUpdate` is handed, and what engine APIs that read input take
/// (`camera.PanZoom2D.update`).
pub const Input = Core.Input;
/// The fold from window events to an `Input` — what `application.Hosted` keeps for the app it runs.
pub const InputState = Core.InputState;
pub const Gpu = Core.Gpu;
/// Audio: sounds, voices, buses and the listener, as a view of a mixer rooted at one bus — what an app
/// declaring audio is handed (`Context.audio`).
pub const Audio = Core.Audio;
/// Frame-scoped recording: `Frame`, `CommandBuffer`, `RenderPass`, `RenderTarget`.
pub const rendering = Core.rendering;
/// The asset service an app is handed (`Context.assets`): counted loads and unloads, and the loaded
/// assets themselves — an atlas is `Assets.Atlas`, a texture `Assets.Texture`. An interface, so a host
/// may hand what it runs one over its own.
pub const Assets = Core.Assets;
/// Each interface's one error set, across a binary boundary: what an implementation narrows onto
/// (`implement`, `narrowing`) — a host serving what it runs its own `Assets`, its own canvas.
pub const boundary = Core.boundary;

/// What every renderer is built from; what an app names of it is how light reaches a display — the
/// tonemap and bloom an environment says, in every renderer's terms. See `render_parts/display.zig`.
pub const render_parts = struct {
    pub const Tonemap = @import("render_parts/display.zig").Tonemap;
    pub const Bloom = @import("render_parts/display.zig").Bloom;
};
/// The assets one owner has loaded, any kind, one reference each, given back in `deinit`. See
/// `assets/AssetSet.zig`.
pub const AssetSet = @import("assets/AssetSet.zig");
pub const camera = @import("camera/cameras.zig");
// Grouped here, not in a namespace file in the directory: `renderer2d.zig` beside `Renderer2D.zig`
// is one file on a case-insensitive disk.
/// The 2D renderer, the components it draws — sprites, tilemaps, text, shapes and lights — and its
/// background layers and screen layer.
pub const renderer2d = struct {
    /// The renderer: background layers, then depth-sorted sprites, into scene images it owns; lit,
    /// bloomed and tonemapped onto whatever output `render` is handed; a screen layer over that.
    pub const Renderer2D = @import("renderer2d/Renderer2D.zig");
    /// Sprites: the `Sprite` component, `SpriteRef`, and turning one, or one frame of an atlas, into a
    /// quad. What animates one is `animation`.
    pub const sprite = @import("renderer2d/sprite/sprites.zig");
    /// Tilemaps, drawn: the `Tilemap` component and the quads a map's cells make. What collides is
    /// physics' (`physics2d.tilemap`).
    pub const tilemap = @import("renderer2d/tilemap/tilemaps.zig");
    /// Text: the `Text` component, laying a string out in a font, and drawing it as distance-field
    /// quads.
    pub const text = @import("renderer2d/text/texts.zig");
    /// Shapes: the `Shape` component — a rectangle or a circle, filled or outlined — and drawing one.
    pub const shape = @import("renderer2d/shape/shapes.zig");
    /// Background layers drawn from texture assets, sized and sampled as each texture says.
    pub const background = @import("renderer2d/background.zig");
    /// The screen layer's space — pixels of the output, from its bottom-left — and placing against
    /// its corners and edges.
    pub const screen = @import("renderer2d/screen/screen.zig");
    /// Light: the `Light` component and the `Environment` (ambient, exposure, tonemap, bloom).
    pub const light = @import("renderer2d/light/lights.zig");
};
/// The 3D renderer, and the components it draws — meshes — and how a scene is lit.
pub const renderer3d = struct {
    /// The renderer: meshes, depth-tested and shaded, into scene images it owns; exposed and tonemapped
    /// onto whatever output `render` is handed.
    pub const Renderer3D = @import("renderer3d/Renderer3D.zig");
    /// Meshes: the `Mesh` component.
    pub const mesh = @import("renderer3d/mesh/meshes.zig");
    /// How a 3D scene is lit: the `Environment`.
    pub const light = @import("renderer3d/light/lights.zig");
};
/// Audio in a scene: the `Source` component — a sound an entity plays from where it is, in either kind of
/// world — and the `SourceSet` that plays entities' sources. See `audio/audio.zig`.
pub const audio = @import("audio/audio.zig");
// Grouped here for the same reason as `renderer2d`: `ui.zig` beside `Ui.zig` is one file on a
// case-insensitive disk.
/// A game's own UI, immediate-mode, on the screen layer: windows, text, buttons, icons, progress bars,
/// item slots and tooltips, in the game's font and art — and the input it leaves the game.
pub const ui = struct {
    /// The UI: a step's windows and widgets, what they draw, and the input they did not take.
    pub const Ui = @import("ui/Ui.zig");
    /// How a `Ui` looks: its font, its panels' art, colors and spacing.
    pub const Style = @import("ui/Style.zig");
    /// How an element is drawn beside where it rests: moved, scaled, turned and faded.
    pub const Pose = @import("ui/Pose.zig");
    /// How a pose moves toward its target: by a spring, or along a curve over a fixed time.
    pub const Easing = @import("ui/easing.zig").Easing;
    /// A damped spring pulling a value toward a target.
    pub const Spring = @import("ui/Spring.zig");
    /// Boxes sized to fit, grow, a fixed size or a share, laid out in Clay's model: what a `Ui`'s
    /// elements are placed by.
    pub const Layout = @import("ui/Layout.zig");
};
/// Animation, a system of its own: an entity's sprite animated by an animator asset — its states,
/// parameters and transitions — run as a state machine per sprite. See `animation/animations.zig`.
pub const animation = @import("animation/animations.zig");
/// 2D rigs: a skeleton of bones with sprite parts on them, animated by clips. See `rig2d/rigs.zig`.
pub const rig2d = @import("rig2d/rigs.zig");
/// What every kind of scene shares: how authored entities are stored and saved (`scene.storage`), the
/// tag and its rules, and the hierarchy parents make, generic over a kind's components.
pub const scene = @import("scene/scenes.zig");
/// 2D scenes, the authored side: `scene2d.Scene2D`, a 2D scene asset deserialized — the engine's 2D
/// components and nothing else, each entity found by its tag, and its settings — prefab instances
/// resolved, and `scene2d.load`.
pub const scene2d = @import("scene2d/scene2d.zig");
/// 3D scenes, the authored side: `scene3d.Scene3D`, a 3D scene asset deserialized — the engine's 3D
/// components and nothing else, each entity found by its tag, and its settings — and `scene3d.load`.
pub const scene3d = @import("scene3d/scene3d.zig");
/// The engine's live 2D world, opt-in: a scene's entities, the systems they move in, and their drawables
/// in a renderer it borrows — updated and rendered as one; `World2D.With(GameComponents)` with a game's
/// own components on its entities too. See `world2d/world.zig`.
pub const World2D = @import("world2d/world.zig").World(struct {});
/// A rig of a `rig2d.RigSet` drawn by a `renderer2d.Renderer2D`: its parts handed to the renderer as a
/// figure, and each pose handed on — what `World2D` does for its rigs, for an app running rigs itself.
/// See `world2d/RigFigure.zig`.
pub const RigFigure = @import("world2d/RigFigure.zig");
/// The engine's live 3D world, opt-in: a 3D scene's entities and their drawables in a renderer it
/// borrows. See `world3d/World3D.zig`.
pub const World3D = @import("world3d/World3D.zig");
/// 2D physics: colliders, a `Simulation` of bodies, their contacts, dynamics and casts, and the components
/// it consumes — `BodyDesc`, `tilemap.TilemapCollider`.
pub const physics2d = @import("physics2d/physics2d.zig");
/// 3D physics: colliders, a `Simulation` of bodies, their contacts, dynamics, sleep and casts, and the
/// component it consumes — `BodyDesc`. See `physics3d/physics3d.zig`.
pub const physics3d = @import("physics3d/physics3d.zig");
/// What every physics system shares: collision `Layers`, and the `QueryFilter` a simulation's queries
/// find bodies by. See `physics_parts/physics_parts.zig`.
pub const physics_parts = @import("physics_parts/physics_parts.zig");

test {
    // Zig collects tests only from files the root pulls in for analysis; without this block the
    // binary builds, reports success and runs nothing. It names every file, tests or not, so a test
    // written later runs. A directory with a namespace file names its own files in that file's block.
    _ = @import("renderer2d/Renderer2D.zig");
    _ = @import("renderer2d/SpritePass.zig");
    _ = @import("renderer2d/BackgroundPass.zig");
    _ = @import("renderer2d/PostPass.zig");
    _ = @import("renderer2d/LightPass.zig");
    _ = @import("renderer2d/SilhouettePass.zig");
    _ = @import("render_parts/BloomPass.zig");
    _ = @import("render_parts/display.zig");
    _ = @import("render_parts/fullscreen.zig");
    _ = @import("render_parts/pipeline_cache.zig");
    _ = @import("render_parts/culling.zig");
    _ = @import("render_parts/record_buffer.zig");
    _ = @import("renderer2d/SceneImages.zig");
    _ = @import("renderer2d/Lines.zig");
    _ = @import("renderer2d/screen/screen.zig");
    _ = @import("renderer2d/background.zig");
    _ = @import("renderer2d/light/lights.zig");
    _ = @import("renderer2d/sprite/sprites.zig");
    _ = @import("renderer2d/rig/PartSet.zig");
    _ = @import("renderer2d/rig/silhouette.zig");
    _ = @import("renderer2d/tilemap/tilemaps.zig");
    _ = @import("renderer2d/text/texts.zig");
    _ = @import("renderer2d/shape/shapes.zig");
    _ = @import("renderer3d/Renderer3D.zig");
    _ = @import("renderer3d/ForwardPass.zig");
    _ = @import("renderer3d/LightClusters.zig");
    _ = @import("renderer3d/ShadowPass.zig");
    _ = @import("renderer3d/DrawList.zig");
    _ = @import("renderer3d/PostPass.zig");
    _ = @import("renderer3d/LinesPass.zig");
    _ = @import("renderer3d/SceneImages.zig");
    _ = @import("renderer3d/Samplers.zig");
    _ = @import("renderer3d/mesh/meshes.zig");
    _ = @import("renderer3d/light/lights.zig");
    _ = @import("audio/audio.zig");
    _ = @import("camera/cameras.zig");
    _ = @import("camera/Orthographic.zig");
    _ = @import("camera/Perspective.zig");
    _ = @import("camera/frustum.zig");
    _ = @import("camera/SceneCamera.zig");
    _ = @import("camera/Camera.zig");
    _ = @import("camera/NdcToWorld.zig");
    _ = @import("camera/PanZoom2D.zig");
    _ = @import("camera/Follow2D.zig");
    _ = @import("camera/Fly3D.zig");
    _ = @import("camera/Orbit3D.zig");
    _ = @import("world2d/world.zig");
    _ = @import("world2d/RigAssets.zig");
    _ = @import("world2d/RigFigure.zig");
    _ = @import("world3d/World3D.zig");
    _ = @import("world_parts/entities.zig");
    _ = @import("world_parts/game_components.zig");
    _ = @import("animation/animations.zig");
    _ = @import("rig2d/rigs.zig");
    _ = @import("assets/AssetSet.zig");
    _ = @import("physics2d/physics2d.zig");
    _ = @import("physics_parts/physics_parts.zig");
    _ = @import("physics3d/physics3d.zig");
    _ = @import("scene/scenes.zig");
    _ = @import("scene2d/scene2d.zig");
    _ = @import("scene3d/scene3d.zig");
    _ = @import("ui/Ui.zig");
    _ = @import("ui/Style.zig");
    _ = @import("ui/Spring.zig");
    _ = @import("ui/Pose.zig");
    _ = @import("ui/easing.zig");
    _ = @import("ui/Animation.zig");
    _ = @import("ui/Layout.zig");
}
