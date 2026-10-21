//! The platformer's game, as a module: the app the runtime runs, and what the editor hosts.
//!
//! A project's game module exports `Game`, an app (`project.zon`'s `game`). Its scenes hold the
//! engine's components only (`engine.scene`), so there is nothing else to export.

pub const Game = @import("Game.zig");
