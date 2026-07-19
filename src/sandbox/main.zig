const std = @import("std");
const Io = std.Io;

const vulkan_api = @import("vulkan_api");
const glfw_api = @import("glfw_api");
const engine = @import("engine");
const SbLayer = @import("SbLayer.zig");
const shutdown = @import("shutdown.zig");

const Layer = engine.Layer;

pub fn main(_: std.process.Init) !void {
    shutdown.installSignalHandlers();

    var debug_allocator = std.heap.DebugAllocator(.{}){};
    defer _ = debug_allocator.deinit();

    const allocator = debug_allocator.allocator();

    var threaded = std.Io.Threaded.init(allocator, .{});
    defer threaded.deinit();

    const io = threaded.io();

    var glfw_ctx = try glfw_api.Context.init(allocator);
    defer glfw_ctx.deinit();

    var vulkan_ctx = try vulkan_api.Context.init(
        allocator,
        .{ .app_name = "Sanbox" },
        glfw_api.gi.vulkanWsiSupport(),
    );
    defer vulkan_ctx.deinit();

    const ws_ctx = glfw_ctx.windowSystemContext();
    const gfx_ctx = vulkan_ctx.graphicsContext();

    var sb_layer: SbLayer = undefined;
    sb_layer.allocator = allocator;
    sb_layer.io = io;
    const layer = Layer.init(&sb_layer);

    var app = engine.Application.init(
        allocator,
        io,
        .{ .ws = ws_ctx, .gfx = gfx_ctx },
        .{},
    );
    defer app.deinit();
    app.app_ctx.pushLayer(layer);

    try app.run();
}
