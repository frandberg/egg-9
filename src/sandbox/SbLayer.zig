const std = @import("std");
const engine = @import("engine");
const shutdown = @import("shutdown.zig");

const Layer = engine.Layer;
const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const SurfaceHandle = engine.Graphics.SurfaceHandle;
const Renderer = engine.Renderer;
const AppContext = engine.Application.Context;
const BufferHandle = engine.Graphics.Buffer.Handle;

const buffer_data = [8]u8{ 1, 2, 3, 4, 5, 6, 7, 8 };
const upload_data = [4]u8{ 9, 10, 11, 12 };
allocator: std.mem.Allocator,
window_handle: WindowHandle,
surface_handle: SurfaceHandle,
test_buffer: BufferHandle,

const SbLayer = @This();

const log = std.log.scoped(.sandbox);

const window_spec = engine.WindowSystem.WindowSpec{
    .size = .{
        .width = 600,
        .height = 600,
    },
    .title = "sandbox",
};

pub fn onAttach(self: *SbLayer, app_ctx: *AppContext) void {
    self.window_handle = app_ctx.ws.createWindow(window_spec) catch unreachable;
    self.surface_handle = app_ctx.ws.windowSurface(self.window_handle).?;

    var reader = std.Io.Reader.fixed(&buffer_data);
    self.test_buffer = app_ctx.gfx.ctx.createStaticBuffer(.vertex, buffer_data.len, &reader) catch unreachable;

    var upload_reader = std.Io.Reader.fixed(&upload_data);
    app_ctx.gfx.uploadBuffer(self.test_buffer, 4, upload_data.len, &upload_reader) catch unreachable;
}

pub fn onDetach(self: *SbLayer, app_ctx: *AppContext) void {
    app_ctx.gfx.ctx.destroyBuffer(self.test_buffer);
    app_ctx.ws.destroyWindow(self.window_handle);
}

pub fn onEvent(_: *SbLayer, app_ctx: *AppContext, event: Event) bool {
    if (event == .window_quit) {
        app_ctx.quit();
    }
    return true;
}

pub fn onUpdate(_: *SbLayer, app_ctx: *AppContext, _: f32) void {
    if (shutdown.consumeShutdownRequest()) {
        app_ctx.quit();
    }
}

pub fn onRender(self: *SbLayer, renderer: *Renderer) void {
    const size = renderer.graphics().surfaceSize(self.surface_handle) catch unreachable;

    const attachments = [_]Renderer.RenderPassAttachment{.{
        .target = .{ .surface = self.surface_handle },
        .usage = .color,
        .clear_value = .{ .color = .{ 0.15, 0.25, 0.85, 1.0 } },
    }};

    const maybe_pass = renderer.beginRenderPass(.{
        .attachments = &attachments,
        .size = size,
    }) catch unreachable;

    if (maybe_pass) |pass| {
        pass.end();
    }
}
