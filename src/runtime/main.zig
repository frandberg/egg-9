const std = @import("std");
const app = @import("app");
const Runtime = @import("runtime.zig").Runtime;

/// The app's `std_options`, when its root module declares one — how an app installs a `logFn`, which
/// only the root module of an executable can, and this file is that root. The editor's log panel
/// collects the program's log this way.
pub const std_options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};

pub fn main(init: std.process.Init) !void {
    const runtime = try Runtime(app.app_desc).init(init.gpa, init.io, init.environ_map);
    defer runtime.deinit();

    try runtime.run();
}
