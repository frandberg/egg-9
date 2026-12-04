//! The program: Courtyard's game, run by the runtime on GLFW and the GPU backend its build chooses, in
//! one window, starting on its first scene. The game itself is `game/`; the editor runs the same game
//! in a panel of its own, on the scene being edited.

const application = @import("application");
const game = @import("game");
const asset_names = @import("asset_names");

pub const app_desc: application.Desc = .{
    .app = game.Game,
    .platform = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
    .windows = &.{
        .{ .canvas = .main, .spec = .{ .title = "Courtyard", .size = .{ .width = 1280, .height = 720 } } },
    },
    .start_scene = asset_names.courtyard,
};
