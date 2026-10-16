//! The sandbox's authored components: the components a scene entity may have — the engine's, which
//! the editor knows how to draw and edit, and the game's own, which it edits by reflection.
//!
//! Part of the game module (`Game.zig` beside it, the module's root and the game type), which is what
//! the editor imports: the type names them as part of the applet interface (`engine.applet`) — the editor contract in `editor/CLAUDE.md`.
//!
//! Imports only `egg-9`, so it can become a module of its own again the day something wants the
//! components without the game — a schema exporter, a converter. Nothing does yet.

const engine = @import("egg-9");

/// What an entity in `assets/scenes/level.json` may have — at most one of each. What each entity in
/// the file is *for* is recorded in `sandbox/CLAUDE.md`, since JSON cannot say it.
pub const Components = struct {
    name: engine.scene.Name,
    /// `z` is depth: farther is larger, and `Renderer2D` draws farthest first.
    transform: engine.scene.Transform,
    sprite: engine.renderer2d.sprite.Sprite,
    /// Physics: the level is static, crates are dynamic, the player and the spinning saw are
    /// kinematic; coins and the saw are sensors, the planks one-way. The collider is centred on the
    /// entity's transform and turns with it.
    body: engine.physics.BodyDesc,
    /// A grid of tiles drawn as one entity — the ground, the platforms, the grass in front — its cells
    /// in `assets/tilemaps/`.
    tilemap: engine.renderer2d.tilemap.Tilemap,
    /// What a tilemap's solid cells collide as: merged static boxes. The renderer's component and
    /// physics' are two, named alike, so a map can draw without colliding.
    tilemap_collider: engine.physics.tilemap.TilemapCollider,
    /// What touching it does. Absent for scenery.
    role: Role,
    spin: Spin,
};

/// What an entity means to the game. The body says how it moves; this says what touching it does.
pub const Role = enum {
    /// Moved by the player's input. At most one in a scene; a second is ignored.
    player,
    /// Collected on touch.
    coin,
    /// Sends the player back to the start on touch.
    hazard,
};

/// Turns the entity — its sprite and its body — at a constant rate.
pub const Spin = struct {
    /// Radians per second, anticlockwise.
    speed: f32,
};
