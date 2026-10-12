//! The sandbox's authored components, and how its art is shown.
//!
//! Part of the game module (`root.zig` beside it), which is what the editor imports: `Game` names
//! both as part of the game interface (`engine.game`) — the editor contract in `editor/CLAUDE.md`:
//!
//! - `Components`, the components a scene entity may have — the engine's, which the editor knows how
//!   to draw and edit, and the game's own, which it edits by reflection;
//! - `art`, how the art is shown, so the editor's viewport matches the game.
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
    sprite: engine.Sprite,
    /// Physics: the level is static, crates are dynamic, the player and the spinning saw are
    /// kinematic; coins and the saw are sensors, the planks one-way. The collider is centred on the
    /// entity's transform and turns with it.
    body: engine.physics.BodyDesc,
    /// The ground: one entity, its tiles in `assets/tilemaps/ground.json`, its solid cells merged
    /// into a few static boxes.
    tilemap: engine.Tilemap,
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

/// How the art is shown. Here rather than in the app because the editor must draw what the game draws.
pub const art: engine.game.Art = .{
    // A 16 px tile is one world unit, so a level is laid out on a whole-number grid.
    .world_per_pixel = 1.0 / 16.0,
    // Three screen pixels per art pixel at the starting zoom: a whole multiple, so nearest-filtered
    // art pixels stay square and even. Zooming away from it is allowed and uneven.
    .pixels_per_unit = 48,
    // Pixel art: a magnified texel stays a hard-edged square.
    .filter = .nearest,
};
