const std = @import("std");
const application = @import("application");
const Application = @import("Application.zig");
const layout = @import("ui/layout.zig");
const log = @import("panels/log_sink.zig");

/// The editor keeps what the program logs for its Log panel, as well as writing it to stderr. The
/// runtime forwards this from the app's root (`src/runtime/CLAUDE.md`).
pub const std_options: std.Options = .{ .logFn = log.logFn };

pub const app_desc: application.Desc = .{
    .app = Application,
    .platform = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
    .windows = &.{
        .{ .canvas = .main, .spec = .{ .title = layout.editor_name, .size = .{ .width = 1280, .height = 800 } } },
    },
};
