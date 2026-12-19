const std = @import("std");
const app = @import("app");
const Runtime = @import("runtime.zig").Runtime;
const gpu_backend = @import("platform/gpu_backend.zig");
const headless = @import("platform/headless.zig");
const loop = @import("platform/loop.zig");
const window_system = @import("platform/window_system.zig");

/// The app's `std_options`, when its root module declares one — how an app installs a `logFn` or sets
/// a level, which only the root module of an executable can, and this file is that root. The backends'
/// default levels follow the app's own `log_scope_levels`, so an app naming a backend's scope wins:
/// `std.log` takes the first match.
pub const std_options: std.Options = options: {
    var options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};
    options.log_scope_levels = options.log_scope_levels ++ &gpu_backend.default_log_scope_levels;
    break :options options;
};

pub fn main(init: std.process.Init) !void {
    // The process's arena holds them for its whole life; the app reads what follows the executable.
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const app_args = if (args.len > 0) args[1..] else args;
    // A headless run, when the environment asks for one, decided before any window system starts.
    const headless_run = headless.fromEnviron(init.environ_map);
    const Program = Runtime(app.app_desc);
    // A program on a window system is run by its driver, unless the run is headless; a headless one by
    // a loop of its own, with no display to wait for.
    if (comptime app.app_desc.platform.window_system != null) {
        if (headless_run) |run| return loop.run(Program, null, run, init.gpa, init.io, init.environ_map, app_args);
        try window_system.run(Program, init.gpa, init.io, init.environ_map, app_args);
    } else {
        try loop.run(Program, null, headless_run orelse .{ .headless = true }, init.gpa, init.io, init.environ_map, app_args);
    }
}
