//! The sandbox's game, as a module: what its shell runs and what the editor hosts.
//!
//! The editor contract (`editor/CLAUDE.md`): `Game`, the game type, which names its scene components
//! (`Components`).

pub const Game = @import("Game.zig").Game;
