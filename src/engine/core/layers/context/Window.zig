const gfx = @import("graphics");
const ws = @import("window_system");
const utils = @import("utils");

pub const WindowHandle = ws.window.Handle;
pub const WindowSpec = ws.window.Spec;

const WindowContext = @This();

ws_ctx: ws.Context,
gfx_ctx: gfx.Context,

window_to_render_target: utils.ArrayMap(u32, u32),

pub fn createWindow(self: *WindowContext, spec: WindowSpec) WindowHandle {
    const window_handle = self.ws_ctx.createWindow(spec);
    _ = window_handle;
}
