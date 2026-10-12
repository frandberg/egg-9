//! The sandbox's authored entity type, and how an editor shows one.
//!
//! Its own file, and its own build module, because two programs read it: the sandbox builds its live
//! world from it, and the editor (`editor/`) edits scenes of it. This is the whole contract between a
//! game and the editor — see `editor/CLAUDE.md`:
//!
//! - `Entity`, the authored type a scene file holds;
//! - `editorView`, how an entity looks in the editor's viewport: which sprite, where, and its
//!   collider if it has one;
//! - `pixels_per_unit` and `filter`, how the art is shown, so the editor's viewport matches the game.
//!
//! Imports only `egg-9`, so the editor can take it as a module without taking the rest of the game.

const engine = @import("egg-9");
const math = engine.math;

/// An **authored** sprite: what `assets/scenes/level.json` holds, and all a level editor edits. What
/// each entity in the file is *for* is recorded in `sandbox/CLAUDE.md`, since JSON cannot say it.
pub const Entity = struct {
    /// `z` is depth: farther is larger, and `BatchRenderer` draws farthest first.
    position: math.Vec3f,
    sprite: engine.SpriteRef,
    tint: math.Vec4f = .{ .x = 1, .y = 1, .z = 1, .w = 1 },
    /// Radians per second.
    spin_speed: f32 = 0,
    /// Shape for physics, or `null` for decoration. Exercises a `union(enum)` inside an optional in a
    /// scene file, as well as physics.
    collider: ?engine.physics.Collider = null,
    /// Who moves the body, when there is a collider: the level is static, crates are dynamic, the
    /// player and the spinning saw are kinematic.
    body: engine.physics.Kind = .static,
    /// Reported, never pushed: coins and hazards.
    sensor: bool = false,
    /// Blocks only from above: the plank platforms.
    one_way: bool = false,
    /// What the game does with it beyond physics.
    role: Role = .scenery,
};

/// What an entity means to the game. The physics fields say how it moves; this says what touching it
/// does.
pub const Role = enum {
    scenery,
    /// Moved by the player's input. At most one in a scene; a second is ignored.
    player,
    /// Collected on touch.
    coin,
    /// Sends the player back to the start on touch.
    hazard,
};

/// World units per atlas pixel: a 16 px tile is one world unit, so a level is laid out on a whole-
/// number grid. Here rather than in the app because the editor must draw sprites at the size the
/// game does.
pub const world_per_pixel: f32 = 1.0 / 16.0;

/// Screen pixels per world unit at the starting zoom: three per art pixel. A whole multiple, so
/// nearest-filtered art pixels stay square and even; zooming away from it is allowed and uneven.
pub const pixels_per_unit: f32 = 48;

/// How the art is filtered: it is pixel art, so a magnified texel stays a hard-edged square. Here
/// beside the scale, and for the same reason — the editor must draw what the game draws.
pub const filter: engine.Gpu.Sampler.Filter = .nearest;

/// How an entity is drawn: the sprite, and where.
pub fn placement(entity: Entity) engine.SpritePlacement {
    return .{ .position = entity.position, .world_per_pixel = world_per_pixel, .tint = entity.tint };
}

/// What the editor needs to show an entity. Read by field name, so this is the shape the editor
/// expects of every game's scene module.
pub const EditorView = struct {
    sprite: engine.SpriteRef,
    placement: engine.SpritePlacement,
    /// Drawn as an outline, placed at the sprite's centre and turned with it — where the sandbox
    /// puts the body.
    collider: ?engine.physics.Collider,
};

pub fn editorView(entity: Entity) EditorView {
    return .{ .sprite = entity.sprite, .placement = placement(entity), .collider = entity.collider };
}
