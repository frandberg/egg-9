const std = @import("std");
const app = @import("app");
const Runtime = @import("runtime.zig").Runtime;
const gpu_backend = @import("platform/gpu_backend.zig");

/// The app's `std_options`, when its root module declares one — how an app installs a `logFn`, which
/// only the root module of an executable can, and this file is that root. The editor's log panel
/// collects the program's log this way. With them, the GPU backend's log level from the program's
/// config (`VulkanConfig.log_level`), which also only a root can set.
pub const std_options: std.Options = options: {
    var options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};
    options.log_scope_levels = gpu_backend.listLogScopeLevels(app.app_desc.platform.gpu) ++ options.log_scope_levels;
    break :options options;
};

pub fn main(init: std.process.Init) !void {
    const runtime = try Runtime(app.app_desc).init(init.gpa, init.io, init.environ_map);
    defer runtime.deinit();

    try runtime.run();
}
