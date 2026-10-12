//! The sandbox program: its game, alone in a window.
//!
//! The default shell (the `shell` module) does the program's part — the window, its surface, loading the scene,
//! input, resizes, quitting — so the sandbox's own code is the game (`game/`). A game wanting more of
//! a program than that writes its own shell against the same game interface.

const application = @import("application");
const game = @import("game");
const asset_names = @import("asset_names");

const Shell = @import("shell").Shell(.{
    .game = game.Game,
    .config = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
    .window = .{ .size = .{ .width = 960, .height = 540 }, .title = "sandbox" },
    .scene = asset_names.level,
});

pub const app_desc = application.Desc{
    .application = Shell,
    .config = Shell.config,
};
