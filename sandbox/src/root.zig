//! The sandbox program: its game, run by the runtime on GLFW and Vulkan.
//!
//! The game (`game/`) is the app: it declares the output it draws to, and the runtime makes it a
//! window. What is the program's alone is the platform it runs on — which the editor, hosting the same
//! game, does not share.

const application = @import("application");
const game = @import("game");

pub const app_desc = application.Desc{
    .application = game.Game,
    .config = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
};
