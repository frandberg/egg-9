//! The sandbox program: its game, alone in a window.
//!
//! The engine's default shell does the program's part — the window, its surface, loading the scene,
//! input, resizes, quitting — so the sandbox's own code is the game (`game/`). A game wanting more of
//! a program than that writes its own shell against the same game interface; see
//! `engine.game.Shell`.

const engine = @import("egg-9");
const game = @import("game");
const asset_names = @import("asset_names");

const Shell = engine.game.Shell(.{
    .game = game.Game,
    .config = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .vulkan = .{ .enable_rendering = true, .enable_presentation = true } },
    },
    .window = .{ .size = .{ .width = 960, .height = 540 }, .title = "sandbox" },
    .scene = asset_names.level,
});

pub const app_desc = engine.application.Desc{
    .application = Shell,
    .config = Shell.config,
};
