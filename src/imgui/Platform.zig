const std = @import("std");
const core = @import("core");
const c = @import("cimgui");

const WindowSystem = core.WindowSystem;

const Platform = @This();

/// Feeds ImGui from the engine's window system: events in, display size and scale per frame, cursor
/// shape and clipboard out. No `imgui_impl_glfw`.
///
/// **From the event stream, not a second set of window callbacks.** The stock GLFW backend installs
/// its own callbacks on the native window, which would fight the engine's for the same window and
/// tie the editor to GLFW. Everything ImGui needs is already an engine event or a window-system
/// query, so this is a translation, and any window system the engine gains works here unchanged.
window_system: WindowSystem.Context,
window: WindowSystem.WindowHandle,
/// The shape last set, so the window system is only asked when ImGui's choice changes.
cursor: ?WindowSystem.CursorShape = null,
cursor_hidden: bool = false,

/// Must be called with an ImGui context current. Stores `self` as the clipboard user data, so it
/// must not move afterwards — `Gui` holds it by value inside a heap allocation for that reason.
pub fn init(window_system: WindowSystem.Context, window: WindowSystem.WindowHandle) Platform {
    const io = c.igGetIO_Nil();
    io.*.BackendPlatformName = "egg-9";
    io.*.BackendFlags |= c.ImGuiBackendFlags_HasMouseCursors;
    return .{ .window_system = window_system, .window = window };
}

/// Point ImGui's clipboard hooks at this platform. Separate from `init` because it stores `self`'s
/// address, which is only final once the caller has put it where it will stay.
pub fn installClipboard(self: *Platform) void {
    const platform_io = c.igGetPlatformIO_Nil();
    platform_io.*.Platform_ClipboardUserData = self;
    platform_io.*.Platform_GetClipboardTextFn = &getClipboardText;
    platform_io.*.Platform_SetClipboardTextFn = &setClipboardText;
}

/// Hand ImGui one event. Events for other windows are ignored, so an app can forward everything.
pub fn handleEvent(self: *Platform, event: WindowSystem.Event) void {
    const io = c.igGetIO_Nil();
    switch (event) {
        .key => |key| {
            if (!key.window.eql(self.window)) return;
            if (key.action == .repeat) return; // ImGui does its own repeat from held state.
            const down = key.action == .press;
            // Modifiers first, as ImGui asks: shortcuts read them when the key itself arrives.
            c.ImGuiIO_AddKeyEvent(io, c.ImGuiMod_Ctrl, key.mods.control);
            c.ImGuiIO_AddKeyEvent(io, c.ImGuiMod_Shift, key.mods.shift);
            c.ImGuiIO_AddKeyEvent(io, c.ImGuiMod_Alt, key.mods.alt);
            c.ImGuiIO_AddKeyEvent(io, c.ImGuiMod_Super, key.mods.super);
            const imgui_key = imguiKey(key.key);
            if (imgui_key != c.ImGuiKey_None) c.ImGuiIO_AddKeyEvent(io, imgui_key, down);
        },
        .char_input => |char| {
            if (!char.window.eql(self.window)) return;
            c.ImGuiIO_AddInputCharacter(io, char.codepoint);
        },
        .mouse_button => |button| {
            if (!button.window.eql(self.window)) return;
            const index: c_int = switch (button.button) {
                .left => 0,
                .right => 1,
                .middle => 2,
                .four => 3,
                .five => 4,
                // ImGui tracks five buttons.
                else => return,
            };
            c.ImGuiIO_AddMouseButtonEvent(io, index, button.action == .press);
        },
        // Screen coordinates, which is the space `DisplaySize` is in — see `newFrame`.
        .cursor_moved => |moved| {
            if (!moved.window.eql(self.window)) return;
            c.ImGuiIO_AddMousePosEvent(io, moved.position.x, moved.position.y);
        },
        .scrolled => |scrolled| {
            if (!scrolled.window.eql(self.window)) return;
            c.ImGuiIO_AddMouseWheelEvent(io, scrolled.delta.x, scrolled.delta.y);
        },
        .window_focus_changed => |focus| {
            if (!focus.window.eql(self.window)) return;
            c.ImGuiIO_AddFocusEvent(io, focus.focused);
        },
        .window_quit, .window_resized, .window_content_scale_changed => {},
    }
}

/// Size, scale and time for the frame about to start, and the cursor ImGui chose last frame.
///
/// `DisplaySize` is the window in **screen coordinates** — the space cursor positions arrive in — and
/// `DisplayFramebufferScale` the ratio to pixels, which is what the renderer scales clip rects by.
/// Queried every frame rather than tracked from events: the window system reports framebuffer
/// resizes, not screen-coordinate ones, and two queries cost nothing.
pub fn newFrame(self: *Platform, dt: f32) !void {
    const io = c.igGetIO_Nil();
    const window_size = try self.window_system.windowSize(self.window);
    const framebuffer_size = try self.window_system.framebufferSize(self.window);
    io.*.DisplaySize = .{ .x = @floatFromInt(window_size.width), .y = @floatFromInt(window_size.height) };
    if (window_size.width > 0 and window_size.height > 0) {
        io.*.DisplayFramebufferScale = .{
            .x = @as(f32, @floatFromInt(framebuffer_size.width)) / @as(f32, @floatFromInt(window_size.width)),
            .y = @as(f32, @floatFromInt(framebuffer_size.height)) / @as(f32, @floatFromInt(window_size.height)),
        };
    }
    // ImGui asserts a positive step.
    io.*.DeltaTime = if (dt > 0) dt else 1.0 / 60.0;
    try self.updateCursor();
}

fn updateCursor(self: *Platform) !void {
    const io = c.igGetIO_Nil();
    if (io.*.ConfigFlags & c.ImGuiConfigFlags_NoMouseCursorChange != 0) return;
    const imgui_cursor = c.igGetMouseCursor();
    if (imgui_cursor == c.ImGuiMouseCursor_None or io.*.MouseDrawCursor) {
        if (!self.cursor_hidden) try self.window_system.setCursorMode(self.window, .hidden);
        self.cursor_hidden = true;
        return;
    }
    if (self.cursor_hidden) try self.window_system.setCursorMode(self.window, .normal);
    self.cursor_hidden = false;
    const shape = cursorShape(imgui_cursor);
    if (self.cursor == shape) return;
    try self.window_system.setCursorShape(self.window, shape);
    self.cursor = shape;
}

fn cursorShape(cursor: c.ImGuiMouseCursor) WindowSystem.CursorShape {
    return switch (cursor) {
        c.ImGuiMouseCursor_TextInput => .text,
        c.ImGuiMouseCursor_ResizeAll => .resize_all,
        c.ImGuiMouseCursor_ResizeNS => .resize_ns,
        c.ImGuiMouseCursor_ResizeEW => .resize_ew,
        c.ImGuiMouseCursor_ResizeNESW => .resize_nesw,
        c.ImGuiMouseCursor_ResizeNWSE => .resize_nwse,
        c.ImGuiMouseCursor_Hand => .hand,
        c.ImGuiMouseCursor_NotAllowed => .not_allowed,
        // `Wait` and `Progress` have no standard window-system cursor; the arrow is the honest stand-in.
        else => .arrow,
    };
}

fn getClipboardText(ctx: ?*c.ImGuiContext) callconv(.c) [*c]const u8 {
    _ = ctx;
    const self: *Platform = @ptrCast(@alignCast(c.igGetPlatformIO_Nil().*.Platform_ClipboardUserData));
    const text = self.window_system.clipboardText(self.window) orelse return null;
    return text.ptr;
}

fn setClipboardText(ctx: ?*c.ImGuiContext, text: [*c]const u8) callconv(.c) void {
    _ = ctx;
    const self: *Platform = @ptrCast(@alignCast(c.igGetPlatformIO_Nil().*.Platform_ClipboardUserData));
    self.window_system.setClipboardText(self.window, std.mem.span(text));
}

/// The engine's positional key as ImGui's. ImGui's keys are positional too (`ImGuiKey_A` is the key
/// in the A position), so this is a renaming, not a layout translation — text comes through
/// `char_input`.
fn imguiKey(key: WindowSystem.Key) c.ImGuiKey {
    return switch (key) {
        .tab => c.ImGuiKey_Tab,
        .left => c.ImGuiKey_LeftArrow,
        .right => c.ImGuiKey_RightArrow,
        .up => c.ImGuiKey_UpArrow,
        .down => c.ImGuiKey_DownArrow,
        .page_up => c.ImGuiKey_PageUp,
        .page_down => c.ImGuiKey_PageDown,
        .home => c.ImGuiKey_Home,
        .end => c.ImGuiKey_End,
        .insert => c.ImGuiKey_Insert,
        .delete => c.ImGuiKey_Delete,
        .backspace => c.ImGuiKey_Backspace,
        .space => c.ImGuiKey_Space,
        .enter => c.ImGuiKey_Enter,
        .escape => c.ImGuiKey_Escape,
        .apostrophe => c.ImGuiKey_Apostrophe,
        .comma => c.ImGuiKey_Comma,
        .minus => c.ImGuiKey_Minus,
        .period => c.ImGuiKey_Period,
        .slash => c.ImGuiKey_Slash,
        .semicolon => c.ImGuiKey_Semicolon,
        .equal => c.ImGuiKey_Equal,
        .left_bracket => c.ImGuiKey_LeftBracket,
        .backslash => c.ImGuiKey_Backslash,
        .right_bracket => c.ImGuiKey_RightBracket,
        .grave_accent => c.ImGuiKey_GraveAccent,
        .caps_lock => c.ImGuiKey_CapsLock,
        .scroll_lock => c.ImGuiKey_ScrollLock,
        .num_lock => c.ImGuiKey_NumLock,
        .print_screen => c.ImGuiKey_PrintScreen,
        .pause => c.ImGuiKey_Pause,
        .kp_decimal => c.ImGuiKey_KeypadDecimal,
        .kp_divide => c.ImGuiKey_KeypadDivide,
        .kp_multiply => c.ImGuiKey_KeypadMultiply,
        .kp_subtract => c.ImGuiKey_KeypadSubtract,
        .kp_add => c.ImGuiKey_KeypadAdd,
        .kp_enter => c.ImGuiKey_KeypadEnter,
        .kp_equal => c.ImGuiKey_KeypadEqual,
        .left_shift => c.ImGuiKey_LeftShift,
        .left_control => c.ImGuiKey_LeftCtrl,
        .left_alt => c.ImGuiKey_LeftAlt,
        .left_super => c.ImGuiKey_LeftSuper,
        .right_shift => c.ImGuiKey_RightShift,
        .right_control => c.ImGuiKey_RightCtrl,
        .right_alt => c.ImGuiKey_RightAlt,
        .right_super => c.ImGuiKey_RightSuper,
        .menu => c.ImGuiKey_Menu,
        inline .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine => |digit| c.ImGuiKey_0 + @as(c.ImGuiKey, @intCast(@intFromEnum(digit) - @intFromEnum(WindowSystem.Key.zero))),
        inline .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z => |letter| c.ImGuiKey_A + @as(c.ImGuiKey, @intCast(@intFromEnum(letter) - @intFromEnum(WindowSystem.Key.a))),
        inline .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20, .f21, .f22, .f23, .f24 => |function| c.ImGuiKey_F1 + @as(c.ImGuiKey, @intCast(@intFromEnum(function) - @intFromEnum(WindowSystem.Key.f1))),
        inline .kp_0, .kp_1, .kp_2, .kp_3, .kp_4, .kp_5, .kp_6, .kp_7, .kp_8, .kp_9 => |pad| c.ImGuiKey_Keypad0 + @as(c.ImGuiKey, @intCast(@intFromEnum(pad) - @intFromEnum(WindowSystem.Key.kp_0))),
        else => c.ImGuiKey_None,
    };
}

test "contiguous key ranges map by offset onto ImGui's contiguous ranges" {
    // The offset arithmetic is only right if the engine's enum keeps each run contiguous and in
    // order; these pin both ends of every run.
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_A), imguiKey(.a));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_Z), imguiKey(.z));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_0), imguiKey(.zero));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_9), imguiKey(.nine));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_F1), imguiKey(.f1));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_F24), imguiKey(.f24));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_Keypad0), imguiKey(.kp_0));
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_Keypad9), imguiKey(.kp_9));
    // ImGui has no F25.
    try std.testing.expectEqual(@as(c.ImGuiKey, c.ImGuiKey_None), imguiKey(.f25));
}

test "every ImGui cursor ImGui can ask for maps to a window-system shape" {
    try std.testing.expectEqual(WindowSystem.CursorShape.text, cursorShape(c.ImGuiMouseCursor_TextInput));
    try std.testing.expectEqual(WindowSystem.CursorShape.resize_nwse, cursorShape(c.ImGuiMouseCursor_ResizeNWSE));
    try std.testing.expectEqual(WindowSystem.CursorShape.arrow, cursorShape(c.ImGuiMouseCursor_Wait));
}
