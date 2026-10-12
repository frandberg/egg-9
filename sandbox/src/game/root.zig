//! The sandbox's game, as a module: what its shell runs and what the editor hosts.
//!
//! The editor contract (`editor/CLAUDE.md`): `Game`, the function from an app's `Config` to the game
//! type — which names the scene components as `Components` — and how the art is shown.

const scene_types = @import("scene_types.zig");

pub const Game = @import("Game.zig").Game;

/// World units per atlas pixel. See `scene_types.zig`.
pub const world_per_pixel = scene_types.world_per_pixel;
/// Screen pixels per world unit at the starting zoom.
pub const pixels_per_unit = scene_types.pixels_per_unit;
/// How the art is filtered.
pub const filter = scene_types.filter;
