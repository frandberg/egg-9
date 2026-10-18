//! The sandbox's game, as a module: the app the runtime runs, and what the editor hosts.
//!
//! The editor contract (`editor/CLAUDE.md`): `Game`, the app. Its scenes hold the engine's components
//! only (`engine.authoring`), so there is nothing else to name.

pub const Game = @import("Game.zig").Game;
