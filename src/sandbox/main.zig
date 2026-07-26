const std = @import("std");
const Layer = @import("Layer.zig");
const Runtime = @import("Runtime");
const engine = @import("engine");

pub fn main(init: std.process.Init) !void {
    const app_mem = try init.gpa.alloc(u8, 1024 * 1024 * 4);
    defer init.gpa.free(app_mem);

    var runtime: *Runtime = try Runtime.init(init.io, init.gpa, app_mem, Layer.info);
    defer runtime.deinit();

    try runtime.runLoop();
}
