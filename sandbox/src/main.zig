const std = @import("std");
const Application = @import("Application.zig");
const rt = @import("runtime");
const engine = @import("engine");

const platform_caps = rt.PlatformCapabilities{
    .window_system = true,
    .graphics = true,
    .renderer = true,
    .present = true,
};

const Runtime = rt.Runtime(platform_caps);

pub fn main(init: std.process.Init) !void {
    const runtime = try Runtime.init(init.gpa, init.io, .{
        .application = Runtime.genApplicationDesc(Application),
    });
    defer runtime.deinit();

    try runtime.run();
}
