const std = @import("std");
const Layer = @import("Layer.zig");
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
    const runtime = try Runtime.init(init.gpa, init.io);
    defer runtime.deinit();

    var cmd_buffer = runtime.initCommandBuffer();

    const layer_id = cmd_buffer.initLayer(Runtime.genLayerDesc(Layer));
    cmd_buffer.attachLayer(layer_id);

    runtime.submitCommandBuffer(&cmd_buffer);
    try runtime.run();
}
