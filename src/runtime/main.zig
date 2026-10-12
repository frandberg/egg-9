const std = @import("std");
const app = @import("app");
const Runtime = @import("runtime.zig").Runtime;

/// The app's `std_options`, when its root module declares one — how an app installs a `logFn`, which
/// only the root module of an executable can, and this file is that root. The editor's log panel
/// collects the program's log this way.
pub const std_options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};

pub fn main(init: std.process.Init) !void {
    const app_desc = app.app_desc;
    const AppRuntime = Runtime(app_desc.config);
    const runtime = try AppRuntime.init(app_desc.application, init.gpa, init.io, init.environ_map, .{ .fixed_time_step = app_desc.fixed_time_step });
    defer runtime.deinit();

    try runtime.run();
}
