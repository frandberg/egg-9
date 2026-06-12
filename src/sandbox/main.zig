const std = @import("std");
const Io = std.Io;

const vulkan_api = @import("vulkan_api");
const glfw_api = @import("glfw_api");
const engine = @import("engine");

pub fn main(_: std.process.Init) !void {
    var debug_allocator = std.heap.DebugAllocator(.{}){};
    defer _ = debug_allocator.deinit();

    const allocator = debug_allocator.allocator();

    var threaded = std.Io.Threaded.init(allocator, .{});
    defer threaded.deinit();

    //const io = threaded.io();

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

    var ws = engine.WindowSystem.init(allocator, ws_ctx, gfx_ctx);

    const window_handle = try ws.createWindow(.{
        .title = "window title",
        .size = .{
            .width = 600,
            .height = 600,
        },
    });
    defer ws.destroyWindow(window_handle);

    // const window = try ws_ctx.createWindow(.{
    //     .size = .{ .width = 800, .height = 600 },
    //     .title = "Sandbox Window",
    // });
    //
    // const surface_provider = ws_ctx.windowSurfaceProvider(window) orelse return error.WindowSurfaceProviderUnavailable;
    // const surface = try gfx_ctx.createSurface(surface_provider);
    // _ = surface;

    while (true) {
        ws_ctx.pollEvents();
    }
}
