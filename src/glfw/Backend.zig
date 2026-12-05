//! The GLFW window system: windows, input events, cursors and the clipboard behind
//! `core.WindowSystem.Context`. GLFW is process-wide, so a program holds one of these.

const std = @import("std");
const glfw = @import("glfw");
const core = @import("core");
const math = @import("math");

const WindowManager = @import("WindowManager.zig");
const EventQueue = @import("EventQueue.zig");

const WindowSystem = core.WindowSystem;
const Event = WindowSystem.Event;

const Backend = @This();
const WindowHandle = WindowSystem.WindowHandle;
const WindowSpec = WindowSystem.WindowSpec;

allocator: std.mem.Allocator,
window_manager: WindowManager,
event_queue: EventQueue,
/// One GLFW cursor per shape, created the first time a shape is asked for and kept until `deinit`.
/// Standard cursors are process-wide objects, not per-window, so one set serves every window.
cursors: std.EnumArray(WindowSystem.CursorShape, ?*glfw.Cursor) = .initFill(null),

const log = std.log.scoped(.glfw);
/// What `init` fails with: GLFW's own errors, starting it.
pub const InitError = glfw.Error;

pub fn init(allocator: std.mem.Allocator) InitError!Backend {
    try glfw.init();
    errdefer glfw.terminate();

    const window_manager = WindowManager.init(allocator);
    const event_queue = EventQueue.init(allocator);
    return .{
        .allocator = allocator,
        .window_manager = window_manager,
        .event_queue = event_queue,
    };
}

pub fn deinit(self: *Backend) void {
    for (&self.cursors.values) |cursor| if (cursor) |c| glfw.destroyCursor(c);
    self.window_manager.deinit();
    self.event_queue.deinit();
    glfw.terminate();
}

pub fn windowSystemContext(self: *Backend) WindowSystem.Context {
    return .{
        .ctx = self,
        .vtab = &vtab,
    };
}

/// GLFW's own errors past the interface's arrive as `error.Unexpected`, their names logged
/// (`core.boundary.implement`).
const vtab = core.boundary.implement(WindowSystem.Context.VTab, .{
    .create_window = &createWindow,
    .destroy_window = &destroyWindow,
    .set_cursor_mode = &setCursorMode,
    .framebuffer_size = &framebufferSize,
    .window_size = &windowSize,
    .content_scale = &contentScale,
    .set_cursor_shape = &setCursorShape,
    .clipboard_text = &clipboardText,
    .set_clipboard_text = &setClipboardText,
});

/// Every event since the last poll, in the order GLFW reported them, in a slice `allocator` owns.
/// When that allocation fails the events are kept for the next poll.
pub fn pollEvents(self: *Backend, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const Event {
    glfw.pollEvents();
    return self.event_queue.takeEvents(allocator);
}

/// The GLFW window behind a handle, for what must call GLFW itself — making a Vulkan surface.
/// `error.WindowNotFound` for a handle no window of this backend has.
pub fn nativeWindow(self: *const Backend, window_handle: WindowHandle) error{WindowNotFound}!*glfw.Window {
    return self.window_manager.findWindow(window_handle) orelse error.WindowNotFound;
}

/// The refresh period of the fastest display connected, in its current mode: `null` while none is
/// connected or none reports its rate. A display whose mode GLFW cannot read counts for nothing.
pub fn findShortestRefreshPeriod(self: *const Backend) ?std.Io.Duration {
    _ = self;
    var fastest: c_int = 0;
    for (glfw.getMonitors()) |monitor| {
        const mode = glfw.getVideoMode(monitor) catch continue;
        fastest = @max(fastest, mode.refresh_rate);
    }
    if (fastest <= 0) return null;
    return .fromNanoseconds(@divTrunc(std.time.ns_per_s, fastest));
}

fn createWindow(ctx: *anyopaque, spec: WindowSpec) !WindowHandle {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const handle = WindowHandle.next();
    try self.window_manager.createWindow(handle, spec);

    const window = self.window_manager.findWindow(handle).?;
    window.setUserPointer(self);
    EventCallbacks.setUp(window);
    return handle;
}

fn destroyWindow(ctx: *anyopaque, handle: WindowHandle) void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    self.window_manager.destroyWindow(handle);
}

fn setCursorMode(ctx: *anyopaque, handle: WindowHandle, mode: WindowSystem.CursorMode) !void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const window = self.window_manager.findWindow(handle) orelse return error.WindowNotFound;

    // GLFW's `disabled` is the one that hides the cursor *and* frees it from the window edges,
    // which is what mouse-look needs. Its `captured` merely confines a visible cursor.
    try glfw.setInputMode(window, .cursor, switch (mode) {
        .normal => glfw.Cursor.Mode.normal,
        .hidden => glfw.Cursor.Mode.hidden,
        .captured => glfw.Cursor.Mode.disabled,
    });
}

fn framebufferSize(ctx: *anyopaque, handle: WindowHandle) !math.Size2Du {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const size = (self.window_manager.findWindow(handle) orelse return error.WindowNotFound).getFramebufferSize();
    return .{ .width = @intCast(@max(size[0], 0)), .height = @intCast(@max(size[1], 0)) };
}

fn windowSize(ctx: *anyopaque, handle: WindowHandle) !math.Size2Du {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const size = (self.window_manager.findWindow(handle) orelse return error.WindowNotFound).getSize();
    return .{ .width = @intCast(@max(size[0], 0)), .height = @intCast(@max(size[1], 0)) };
}

fn contentScale(ctx: *anyopaque, handle: WindowHandle) !math.Vec2f {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const scale = (self.window_manager.findWindow(handle) orelse return error.WindowNotFound).getContentScale();
    return .{ .x = scale[0], .y = scale[1] };
}

fn setCursorShape(ctx: *anyopaque, handle: WindowHandle, shape: WindowSystem.CursorShape) !void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const window = self.window_manager.findWindow(handle) orelse return error.WindowNotFound;
    const slot = self.cursors.getPtr(shape);
    if (slot.* == null) slot.* = try glfw.createStandardCursor(switch (shape) {
        .arrow => .arrow,
        .text => .ibeam,
        .crosshair => .crosshair,
        .hand => .hand,
        .resize_ew => .resize_ew,
        .resize_ns => .resize_ns,
        .resize_nesw => .resize_nesw,
        .resize_nwse => .resize_nwse,
        .resize_all => .resize_all,
        .not_allowed => .not_allowed,
    });
    glfw.setCursor(window, slot.*);
}

fn clipboardText(ctx: *anyopaque, handle: WindowHandle) ?[:0]const u8 {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const window = self.window_manager.findWindow(handle) orelse return null;
    return glfw.getClipboardString(window);
}

fn setClipboardText(ctx: *anyopaque, handle: WindowHandle, text: [:0]const u8) void {
    const self: *Backend = @ptrCast(@alignCast(ctx));
    const window = self.window_manager.findWindow(handle) orelse {
        log.err("clipboard write for unknown window {f}", .{handle});
        return;
    };
    glfw.setClipboardString(window, text);
}

const EventCallbacks = struct {
    fn setUp(window: *glfw.Window) void {
        _ = window.setCloseCallback(&pushQuit);
        _ = window.setFramebufferSizeCallback(&pushFramebufferResize);
        _ = window.setKeyCallback(&pushKey);
        _ = window.setCharCallback(&pushChar);
        _ = window.setMouseButtonCallback(&pushMouseButton);
        _ = window.setCursorPosCallback(&pushCursorPos);
        _ = window.setScrollCallback(&pushScroll);
        _ = window.setFocusCallback(&pushFocus);
        _ = window.setContentScaleCallback(&pushContentScale);
    }

    fn pushContentScale(window: *glfw.Window, x: f32, y: f32) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .window_content_scale_changed = .{
            .window = handle,
            .scale = .{ .x = x, .y = y },
        } });
    }

    fn pushFocus(window: *glfw.Window, focused: glfw.Bool) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .window_focus_changed = .{
            .window = handle,
            .focused = focused == glfw.TRUE,
        } });
    }

    fn pushKey(window: *glfw.Window, key: glfw.Key, scancode: c_int, action: glfw.Action, mods: glfw.Mods) callconv(.c) void {
        // The scancode is the raw platform code; `key` is already the portable position, which is
        // what this engine exposes.
        _ = scancode;
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .key = .{
            .window = handle,
            .key = keyFromGlfw(key),
            .action = actionFromGlfw(action),
            .mods = modsFromGlfw(mods),
        } });
    }

    fn pushChar(window: *glfw.Window, codepoint: u32) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        // GLFW only ever reports scalar values, but the cast has to be total.
        const scalar = std.math.cast(u21, codepoint) orelse return;
        self.event_queue.push(Event{ .char_input = .{ .window = handle, .codepoint = scalar } });
    }

    fn pushMouseButton(window: *glfw.Window, button: glfw.MouseButton, action: glfw.Action, mods: glfw.Mods) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .mouse_button = .{
            .window = handle,
            .button = buttonFromGlfw(button),
            .action = actionFromGlfw(action),
            .mods = modsFromGlfw(mods),
        } });
    }

    fn pushCursorPos(window: *glfw.Window, x: f64, y: f64) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .cursor_moved = .{
            .window = handle,
            .position = .{ .x = @floatCast(x), .y = @floatCast(y) },
        } });
    }

    fn pushScroll(window: *glfw.Window, x: f64, y: f64) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .scrolled = .{
            .window = handle,
            .delta = .{ .x = @floatCast(x), .y = @floatCast(y) },
        } });
    }

    fn pushQuit(window: *glfw.Window) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        self.event_queue.push(Event{ .window_quit = {} });
    }

    fn pushFramebufferResize(window: *glfw.Window, width: c_int, height: c_int) callconv(.c) void {
        const self: *Backend = window.getUserPointer(Backend).?;
        const handle = self.window_manager.findHandle(window) orelse return;
        self.event_queue.push(Event{ .window_resized = .{
            .window = handle,
            .size = .{
                .width = @intCast(@max(width, 0)),
                .height = @intCast(@max(height, 0)),
            },
        } });
    }
};

fn keyFromGlfw(key: glfw.Key) core.Input.Key {
    return switch (key) {
        .unknown => .unknown,
        .space => .space,
        .apostrophe => .apostrophe,
        .comma => .comma,
        .minus => .minus,
        .period => .period,
        .slash => .slash,
        .zero => .zero,
        .one => .one,
        .two => .two,
        .three => .three,
        .four => .four,
        .five => .five,
        .six => .six,
        .seven => .seven,
        .eight => .eight,
        .nine => .nine,
        .semicolon => .semicolon,
        .equal => .equal,
        .a => .a,
        .b => .b,
        .c => .c,
        .d => .d,
        .e => .e,
        .f => .f,
        .g => .g,
        .h => .h,
        .i => .i,
        .j => .j,
        .k => .k,
        .l => .l,
        .m => .m,
        .n => .n,
        .o => .o,
        .p => .p,
        .q => .q,
        .r => .r,
        .s => .s,
        .t => .t,
        .u => .u,
        .v => .v,
        .w => .w,
        .x => .x,
        .y => .y,
        .z => .z,
        .left_bracket => .left_bracket,
        .backslash => .backslash,
        .right_bracket => .right_bracket,
        .grave_accent => .grave_accent,
        .world_1 => .world_1,
        .world_2 => .world_2,
        .escape => .escape,
        .enter => .enter,
        .tab => .tab,
        .backspace => .backspace,
        .insert => .insert,
        .delete => .delete,
        .right => .right,
        .left => .left,
        .down => .down,
        .up => .up,
        .page_up => .page_up,
        .page_down => .page_down,
        .home => .home,
        .end => .end,
        .caps_lock => .caps_lock,
        .scroll_lock => .scroll_lock,
        .num_lock => .num_lock,
        .print_screen => .print_screen,
        .pause => .pause,
        .F1 => .f1,
        .F2 => .f2,
        .F3 => .f3,
        .F4 => .f4,
        .F5 => .f5,
        .F6 => .f6,
        .F7 => .f7,
        .F8 => .f8,
        .F9 => .f9,
        .F10 => .f10,
        .F11 => .f11,
        .F12 => .f12,
        .F13 => .f13,
        .F14 => .f14,
        .F15 => .f15,
        .F16 => .f16,
        .F17 => .f17,
        .F18 => .f18,
        .F19 => .f19,
        .F20 => .f20,
        .F21 => .f21,
        .F22 => .f22,
        .F23 => .f23,
        .F24 => .f24,
        .F25 => .f25,
        .kp_0 => .kp_0,
        .kp_1 => .kp_1,
        .kp_2 => .kp_2,
        .kp_3 => .kp_3,
        .kp_4 => .kp_4,
        .kp_5 => .kp_5,
        .kp_6 => .kp_6,
        .kp_7 => .kp_7,
        .kp_8 => .kp_8,
        .kp_9 => .kp_9,
        .kp_decimal => .kp_decimal,
        .kp_divide => .kp_divide,
        .kp_multiply => .kp_multiply,
        .kp_subtract => .kp_subtract,
        .kp_add => .kp_add,
        .kp_enter => .kp_enter,
        .kp_equal => .kp_equal,
        .left_shift => .left_shift,
        .left_control => .left_control,
        .left_alt => .left_alt,
        .left_super => .left_super,
        .right_shift => .right_shift,
        .right_control => .right_control,
        .right_alt => .right_alt,
        .right_super => .right_super,
        .menu => .menu,
    };
}

fn actionFromGlfw(action: glfw.Action) core.Input.KeyAction {
    return switch (action) {
        .press => .press,
        .release => .release,
        .repeat => .repeat,
    };
}

fn buttonFromGlfw(button: glfw.MouseButton) core.Input.MouseButton {
    return switch (button) {
        .left => .left,
        .right => .right,
        .middle => .middle,
        .four => .four,
        .five => .five,
        .six => .six,
        .seven => .seven,
        .eight => .eight,
    };
}

fn modsFromGlfw(mods: glfw.Mods) core.Input.Modifiers {
    return .{
        .shift = mods.shift,
        .control = mods.control,
        .alt = mods.alt,
        .super = mods.super,
        .caps_lock = mods.caps_lock,
        .num_lock = mods.num_lock,
    };
}
