const math = @import("math");
const window = @import("window.zig");

const WindowHandle = window.Handle;

pub const Event = union(enum) {
    window_quit: void,
    window_resized: struct {
        window: WindowHandle,
        size: math.Size2Du,
    },
};

pub const WindowResized = struct {
    window: WindowHandle,
    size: math.Size2Du,
};
