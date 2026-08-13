const std = @import("std");
const Application = @import("Application.zig");
const rt = @import("runtime");
const engine = @import("egg-9");

const platform_caps = rt.PlatformCapabilities{
    .window_system = true,
    .graphics = true,
    .renderer = true,
    .present = true,
};

const Runtime = rt.Runtime(platform_caps);

pub fn main(init: std.process.Init) !void {
    const runtime = try Runtime.init(Application, init.gpa, init.io, .{});
    defer runtime.deinit();

    try runtime.run();
}
