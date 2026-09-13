const std = @import("std");
const app = @import("app");
const launch = @import("launch.zig");
const Runtime = @import("runtime_loop.zig").Runtime;

pub fn main(init: std.process.Init) !void {
    try launch.configureProcess(init.gpa, init.io);

    const app_desc = app.app_desc;
    const AppRuntime = Runtime(app_desc.capabilities);
    const runtime = try AppRuntime.init(app_desc.application, init.gpa, init.io, init.environ_map, .{});
    defer runtime.deinit();

    try runtime.run();
}
