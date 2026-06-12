const utils = @import("utils");
const math = @import("math");
const ws = @import("window_system");

const WindowHandle = ws.window.Handle;

ctx: *anyopaque,
callbacks: Callbacks,

const Layer = @This();

pub const LayerID = utils.RuntimeID.Type;

pub const Callbacks = struct {
    on_attach: ?*const fn (*anyopaque) void = null,
    on_detach: ?*const fn (*anyopaque) void = null,

    on_update: ?*const fn (ctx: *anyopaque, f32) void = null,

    on_event: OnEvent,

    pub const OnEvent = struct {
        on_window_resize: ?*const fn (ctx: *anyopaque, window_handle: WindowHandle, new_size: math.Size2Du) bool = null,
        on_window_close: ?*const fn (ctx: *anyopaque, window_handle: WindowHandle) bool = null,
    };
};

pub fn onAttach(self: *Layer) void {
    if (self.callbacks.on_attach) |on_attach| {
        on_attach(self.ctx);
    }
}
pub fn onDetach(self: *const Layer) void {
    if (self.callbacks.on_detach) |on_detach| {
        on_detach(self.ctx);
    }
}

pub fn onUpdate(self: *const Layer, time_step_seconds: f32) void {
    if (self.callbacks.on_update) |on_update| {
        on_update(self.ctx, time_step_seconds);
    }
}
pub fn onEvent(self: *const Layer, event: Platform.Event) bool {
    switch (event) {
        .window => {
            if (self.callbacks.on_event.on_window_event) |on_window_event| {
                return on_window_event(self.ctx, event.window_id, event.data);
            }
        },
    }
    return false;
}
pub fn onRender(self: *const Layer, frame_ctx: Renderer.Context.FrameContext) void {
    if (self.callbacks.on_render) |on_render| {
        on_render(self.ctx, frame_ctx);
    }
}
