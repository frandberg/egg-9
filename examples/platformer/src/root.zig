//! The platformer program: its game, run by the runtime on GLFW and Vulkan.
//!
//! The game (`game/`) is the app: it declares the canvas it draws to, and the runtime makes it a
//! window. What is the program's alone is the platform it runs on and what that window is — its
//! title and size — which the editor, hosting the same game in a panel of its own, does not share.
//! `app_desc` is what the runtime reads (`project.zon`'s `program`).

const application = @import("application");
const game = @import("game");

pub const app_desc: application.Desc = .{
    .app = game.Game,
    .platform = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
    .windows = &.{
        .{ .canvas = .main, .spec = .{ .title = "Platformer", .size = .{ .width = 960, .height = 540 } } },
    },
};
