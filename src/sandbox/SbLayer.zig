const std = @import("std");
const engine = @import("engine");

const Layer = engine.Layer;
const Event = engine.WindowSystem.Event;

const WindowHandle = engine.WindowSystem.WindowHandle;
const AppContext = engine.Application.Context;

window_handle: WindowHandle,
render_target_handle: engine.Graphics.RenderTargetHandle,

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
    const surface_handle = app_ctx.ws.windowSurface(self.window_handle).?;
    self.render_target_handle = (app_ctx.gfx.addRenderTarget(.{ .surface = surface_handle }) catch unreachable);

    log.info("window handle: {f}\nsurface_handle: {f}\nrender_target: {f}", .{ self.window_handle, surface_handle, self.render_target_handle });
}

pub fn onDetach(self: *SbLayer, app_ctx: *AppContext) void {
    app_ctx.ws.destroyWindow(self.window_handle);
}

pub fn onEvent(_: *SbLayer, app_ctx: *AppContext, event: Event) bool {
    std.debug.print("event to sb layer: {}\n", .{event});
    if (event == .window_quit) {
        app_ctx.quit();
    }
    return true;
}
