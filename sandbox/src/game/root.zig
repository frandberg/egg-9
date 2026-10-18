//! The sandbox's game, as a module: the app the runtime runs, and what the editor hosts.
//!
//! The editor contract (`editor/CLAUDE.md`): `Game`, the app, which names its scene components
//! (`Components`).

pub const Game = @import("Game.zig").Game;
