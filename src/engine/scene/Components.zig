//! What an authored entity may hold: the engine's components, and no others. An entity is a uuid
//! plus at most one of each; a scene file is these, by these names, and nothing an app defines.
//!
//! **The set is the engine's — a reversal.** A game declared its own (`pub const Components`, the
//! engine's components beside its `Role` and `Spin`), so no tool could read a scene without the game's
//! code, and the editor carried a per-game contract to find the engine's components among the game's.
//! Now a scene says what is there and the app says what it means: a coin is a transform, a sprite and
//! a body, and what touching it does is game code, which finds its coins by tag or by prefab
//! (`asset_names.<scene>_entities`). See `docs/design/closed-scene-format.md`.
//!
//! **Each component is still its consuming system's** (root `CLAUDE.md`, Structure); this file only
//! names them together, which is why it sits above every system rather than in `entities/`, below the
//! renderer that imports it.
//!
//! Field order is the order components are written in a file, so it is the file's diff order too.

const asset = @import("asset");
const entities = @import("../entities/entities.zig");
const sprites = @import("../renderer2d/sprite/sprites.zig");
const tilemaps = @import("../renderer2d/tilemap/tilemaps.zig");
const texts = @import("../renderer2d/text/texts.zig");
const lights = @import("../renderer2d/light/lights.zig");
const physics = @import("../physics/physics.zig");

/// The entity's tag: what code finds it by, as a constant the build generates
/// (`asset_names.level_entities.player`), and what an editor lists it by. Every entity of a scene
/// has one (`findUntagged`), one entity's within its scene and never empty (`entities.Tag`). A
/// prefab's entity has none: its instances have their own.
tag: entities.Tag,
/// The entity this one's `transform` is relative to — where it is placed, turned and scaled from,
/// depth included. Without one, its transform is relative to the world. Where it ends up is
/// `Hierarchy`'s to compute; nothing is stored but this uuid.
parent: asset.EntityUuid,
/// The prefab this entity is an instance of: every component it does not have itself is the prefab's
/// (`scene.resolve`), made whole when the scene is loaded. Its own components are its overrides.
prefab: asset.PrefabHandle,
/// Where it is: `z` is depth, farther is larger, and `Renderer2D` draws farthest first.
transform: entities.Transform,
/// What it looks like: a sprite of an atlas, placed by the transform.
sprite: sprites.Sprite,
/// Which of its sprite's atlas animations it plays.
animation: sprites.SpriteAnimation,
/// How it moves and collides, placed and turned by the transform.
body: physics.BodyDesc,
/// A grid of tiles drawn as one entity, its cells an asset.
tilemap: tilemaps.Tilemap,
/// What a tilemap's solid cells collide as. The renderer's component and physics' are two, so a map
/// can draw without colliding.
tilemap_collider: physics.tilemap.TilemapCollider,
/// Words it writes, in a font, placed by the transform: its position is the first line's baseline.
text: texts.Text,
/// A point light at its position.
light: lights.Light,
/// How the scene is lit and its light reaches the screen. One per scene: the first is used.
environment: lights.Environment,
