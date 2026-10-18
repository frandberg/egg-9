const std = @import("std");
const application = @import("application");
const Application = @import("Application.zig");
const log = @import("log.zig");

/// The editor keeps what the program logs for its Log panel, as well as writing it to stderr. The
/// runtime forwards this from the app's root (`src/runtime/CLAUDE.md`).
pub const std_options: std.Options = .{ .logFn = log.logFn };

pub const app_desc = application.Desc{
    .application = Application,
    .config = .{
        .window_system = .{ .glfw = .{} },
        .gpu = .{ .rendering = true, .presentation = true },
    },
};
