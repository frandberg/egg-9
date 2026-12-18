const std = @import("std");
const application = @import("application");
const Application = @import("Application.zig");
const options = @import("editor_options");
const log = @import("panels/log_sink.zig");

/// The editor keeps what the program logs for its Log panel, as well as writing it to stderr. The
/// runtime forwards this from the app's root (`src/runtime/CLAUDE.md`).
pub const std_options: std.Options = .{ .logFn = log.logFn };

pub const app_desc: application.Desc = .{
    .app = Application,
    .platform = .{
        .window_system = .{},
        .gpu = .{ .rendering = true, .presentation = true },
        .audio = .{},
    },
    .windows = &.{
        .{ .canvas = .main, .spec = .{ .title = options.name, .size = .{ .width = 1280, .height = 800 } } },
    },
    .start_scene = null,
};
